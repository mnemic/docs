# Troubleshooting

Find what an error message means and how to fix it, from a first program that cannot connect to a server that will not start.

Each entry is headed by the message or code you see, so a search for it lands here. Each code links its entry in [errors](MqlReference/errors.md), which says whether to retry it.

## First program problems

A first program fails most often on the server's address, its certificate or its password. The rows follow the order a program meets them: starting, connecting, signing in, running a statement and reading its rows. The address in each message is the one your program connects to, `localhost:5150` for the [quickstart](quickstart.md)'s server.

| Message | Cause | Fix |
|---|---|---|
| Node.js: `SyntaxError: Cannot use import statement outside a module` | The project's `package.json` makes its files CommonJS modules, as `npm init -y` writes `"type": "commonjs"`. | Run `npm pkg set type=module` in the project, as the TypeScript guide's [install](Clients/TypeScript/README.md#install) does, and run the program again. |
| Node.js 22: `SyntaxError: Unexpected identifier 'shop'`, pointing at `await using shop` | Node.js 22 does not know `await using`, which the TypeScript guide's examples use. | Run the examples on Node.js 24 or later. The client itself runs on Node.js 22.12 and later, in a program that closes it with `await shop.close()` instead of `await using`. |
| .NET on Windows: `No connection could be made because the target machine actively refused it.`, from a `SocketException` | No server listens at the URL's host and port: the server is not running, or the URL names another host or port. | Start the server: `docker start mnemic` starts the [quickstart](quickstart.md)'s container, and `docker compose up --detach --wait` the one of [installation](installation.md#run-the-server). Then check the URL's port against the port the container publishes, `127.0.0.1:5150` in both. |
| .NET on Linux and macOS: `Connection refused`, from a `SocketException` | As above. | As above. |
| TypeScript: `Connecting to localhost:5150 (127.0.0.1) failed: connect ECONNREFUSED 127.0.0.1:5150` | As above. | As above. |
| Python: `Could not connect to localhost:5150:`, then the system's refusal, such as `[WinError 10061] No connection could be made because the target machine actively refused it` | As above. | As above. |
| Go: `mnemic: the connection to localhost:5150 failed (the request's outcome is not sent):`, then the system's refusal | As above. | As above. |
| Java: `Could not connect to localhost:5150: No address of localhost:5150 accepted the connection.` | As above. | As above. |
| Rust: `mnemic: no address of localhost:5150 accepted the connection (the request's outcome is not sent):`, then the system's refusal, such as `Connection refused (os error 111)` | As above. | As above. |
| PHP: `The connection to localhost:5150 failed: Unable to connect to tcp://localhost:5150`, then the system's refusal | As above. | As above. |
| .NET: `Connection closed by peer.`, from an `IOException` | The server closed the connection before it answered. Most often the URL begins `tcp://`, and the server's listener takes TLS alone. A server that stopped or restarted meanwhile closes it the same way. | Begin the URL with `tcps://`, and give the fingerprint as the next rows say. If the URL is right, read the [server log](configuration.md#standalone-server-log). |
| TypeScript: `The server closed the connection before the answer arrived.` | As above. | As above. |
| Python and Java: `The server closed the connection before the request was answered.` | As above. | As above. |
| Go: `mnemic: the server closed the connection before the answer arrived (the request's outcome is unknown)` | As above. | As above. |
| Rust: `mnemic: the server closed the connection before the answer arrived (the request's outcome is not sent)` | As above. | As above. |
| PHP: `The connection to localhost:5150 ended before the server answered the Connect.` | As above. | As above. |
| .NET on Windows: `The remote certificate was rejected by the provided RemoteCertificateValidationCallback.` | The client does not trust the server's certificate, which the server made for itself, or the fingerprint you gave names another key. .NET says the same in both cases. | Give the client the server's fingerprint in the URL, `?fingerprint=<fingerprint>`, and check that it is the one on the server's log line that begins `TLS enabled — certificate fingerprint`. |
| .NET on Linux and macOS: `Authentication failed, see inner exception.`, from an `AuthenticationException` whose inner exception says `The remote certificate was rejected by the provided RemoteCertificateValidationCallback.` | The TLS handshake refused the server's certificate, as above. It is no refused sign-in, which answers `Authentication failed.` from the server. | As above. |
| TypeScript: `Connecting to localhost:5150 (127.0.0.1) failed: self-signed certificate` | The client does not trust the certificate the server made for itself. | Add `?fingerprint=<fingerprint>` to the URL, with the fingerprint from the server's log line. |
| Python: `The TLS handshake with localhost:5150 failed: [SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed: self-signed certificate` | As above. | As above. |
| Go: `mnemic: the TLS handshake with localhost:5150 failed (the request's outcome is not sent): tls: failed to verify certificate: x509: certificate signed by unknown authority` | As above. | As above. |
| Java: `The TLS handshake with localhost:5150 failed: (certificate_unknown) PKIX path building failed: sun.security.provider.certpath.SunCertPathBuilderException: unable to find valid certification path to requested target` | As above. | As above. |
| Rust: `mnemic: the TLS handshake with localhost:5150 refused the server's certificate: UnknownIssuer (the request's outcome is not sent): invalid peer certificate: UnknownIssuer` | As above. | As above. |
| PHP: `The TLS handshake with localhost:5150 failed: SSL operation failed with code 1. OpenSSL Error messages: error:0A000086:SSL routines::certificate verify failed` | As above. | As above. |
| TypeScript: `The server's certificate has the fingerprint <fingerprint>, not the one the client was given.` | The fingerprint names another key: the server's data volume is new, so it made a new certificate, or you copied another server's fingerprint. | Copy the fingerprint from the server's current log line. If it changed and you did not expect it to, check why before you trust it ([certificate fingerprints](security.md#certificate-fingerprints)). |
| Python: `The server's certificate does not match the fingerprint it is trusted by.` | As above. | As above. |
| Go: `mnemic: the server's certificate is refused: its fingerprint is <fingerprint>, not the <fingerprint> given` | As above. | As above. |
| Java: `The server's certificate has the fingerprint <fingerprint>, not the trusted <fingerprint>.` | As above. | As above. |
| Rust: `the TLS handshake with localhost:5150 refused the server's certificate: its fingerprint is <fingerprint>, not the trusted <fingerprint>` | As above. | As above. |
| PHP: `The server certificate's fingerprint is <fingerprint>, not the <fingerprint> the connection trusts.` | As above. | As above. |
| `Authentication failed.`, with the code [`AUTHENTICATION_FAILED`](MqlReference/errors.md#authentication_failed) | The user does not exist, the password is wrong, or the account is disabled. | Check the user and password in the URL, and percent-encode a character of the password other than a letter, a digit, `-`, `.`, `_` or `~` ([authentication fails](#authentication-fails)). |
| `Collection '[Shop].[Products]' not found.`, with the code [`COLLECTION_NOT_FOUND`](MqlReference/errors.md#collection_not_found) | The database the URL names has no such collection. The program ran before the guide's setup program created the [sample database](MqlReference/sample-database.md)'s collections, ran on another database, or misspells the name. | Run the guide's setup program once, such as the TypeScript guide's [examples' collections](Clients/TypeScript/README.md#the-examples-collections), and check the database in the URL. |
| `Schema level mismatch: expected 0 but database is at 1.`, with the code [`SCHEMA_LEVEL_MISMATCH`](MqlReference/errors.md#schema_level_mismatch) | The setup program ran a second time. Its `BEGIN MIGRATION 0` runs only on a database no migration has changed, so it changed nothing. | Nothing needs fixing: the collections exist, so run the first program. To start again from an empty database, follow [start over](MqlReference/sample-database.md#start-over). |
| `Permission denied.`, with the code [`INSUFFICIENT_PRIVILEGE`](MqlReference/errors.md#insufficient_privilege) | The user signed in, but its role does not allow the statement on the database. | Grant the user the role the statement needs ([a statement fails with `INSUFFICIENT_PRIVILEGE`](#a-statement-fails-with-insufficient_privilege)). |
| TypeScript: `MnemicRowShapeError: row.Meta is a column the shape does not have.` | A query without `SELECT` returns every field of the collection and then `Meta`, which the decoder's shape lacks. | Name the columns in a `SELECT`, or give the type and its shape the `Meta` column ([read the whole row](Clients/TypeScript/types.md#read-the-whole-row)). |
| Python: `mnemic.models.ShapeError: A row for Customer has the column Meta, which the model does not.` | As above, for a model without a `meta` field. | Name the columns in a `SELECT`, or give the model a `meta: Meta` field bound to `Meta` ([a collection's type](Clients/Python/types.md#a-collections-type)). |

Each client's *Connecting* page shows how it takes the fingerprint ([clients](Clients/README.md)).

## Connecting

### TLS connection fails

- A `tcps://` URL without a fingerprint trusts the certificate authorities the client's platform trusts, which each client guide's *A certificate an authority issued* names. Check the certificate's chain, its host name, its validity and TLS 1.2 or 1.3 support.
- For the certificate a server makes for itself, give the client the fingerprint on the server's `TLS enabled — certificate fingerprint` log line, in its options or the URL's `?fingerprint=`. If both give a fingerprint and the two name different keys, or a .NET application gives a `ServerCertificateValidator` beside one, the client refuses to connect.
- A TypeScript client on Cloudflare Workers cannot trust a fingerprint, and reaches a server only through a certificate a public authority issued ([Cloudflare Workers](Clients/TypeScript/connecting.md#cloudflare-workers)).
- Renewal keeps the fingerprint. A changed fingerprint means a new data volume, a rotation to a new key, or another certificate the operator supplied. Check it out of band before you give clients the new one ([certificate fingerprints](security.md#certificate-fingerprints)).
- The .NET client's `ClientTlsOptions.AcceptAnyServerCertificate` is a control for diagnosis only, and the other clients have none.
- A `tcp://` client cannot talk to a TLS listener, and a `tcps://` client cannot talk to a plaintext one.

### The connection ends after the TLS handshake

A server whose mutual TLS requires a client certificate refuses, in the TLS handshake, a client that presents none or one its client authorities did not issue ([mutual TLS](security.md#mutual-tls)). Under TLS 1.3 the client has finished its side of the handshake by then. So the refusal reaches the client as a connection that ends before the server's first answer, and the server logs `TLS handshake failed from` with the client's address. `mnemic-shell` prints `Could not connect: The connection to <host>:<port> ended after the TLS handshake, before the server answered the Connect`, followed by what such a server does and the reason the platform gives. The .NET client's open fails with the same message.

Under TLS 1.2, which the shell and the .NET client speak on macOS, the refusal comes within the handshake. The message then begins with `The connection to <host>:<port> ended in the TLS handshake`, and the .NET client's open fails with an `AuthenticationException`.

- Present a certificate one of the server's client authorities issued, as each client guide shows, such as the [.NET client's](Clients/DotNet/connecting.md#mutual-tls).
- `mnemic-shell` on another computer, in a container of its own, presents the certificate `--certificate` names ([present a client certificate](shell.md#present-a-client-certificate)). The shell in the server's container needs none of yours: it connects through loopback without one under the default `MNEMIC_TLS_CLIENT_CERTIFICATES=require-remote`, and under `require` presents the one the server issued for its own host. If it runs as another user than the server's, it cannot read that certificate's file and says so.

### Authentication fails

The server answers every refused sign-in with `Authentication failed.` and the code [`AUTHENTICATION_FAILED`](MqlReference/errors.md#authentication_failed), class `User`. It says the same whether the user does not exist, the password is wrong, the account is disabled or too many attempts failed, and never says which ([authentication](Protocol/connection.md#authentication)). The shell prints it as `Could not connect: ERROR AUTHENTICATION_FAILED (User): Authentication failed.`

1. Check the user name and the password in the URL. Percent-encode a character of the password other than a letter, a digit, `-`, `.`, `_` or `~`.
2. Check that the user may use the database the URL names: `LIST GRANTS [<user>]` lists its grants ([create an application user](operations.md#create-an-application-user)).
3. After many failed attempts from one address, wait: the server admits one more attempt every 2 seconds ([users and roles](MqlReference/auth-admin.md#roles-and-per-database-authorization)).

### A statement fails with `INSUFFICIENT_PRIVILEGE`

A statement that the user's role does not allow on the database fails with `Permission denied.` and the code [`INSUFFICIENT_PRIVILEGE`](MqlReference/errors.md#insufficient_privilege), class `User`. The shell prints `ERROR INSUFFICIENT_PRIVILEGE (User): Permission denied.` What each statement needs:

| Statements | Permission | Roles that grant it |
|---|---|---|
| Reads, `SUBSCRIBE`, `BEGIN TRANSACTION`, `COMMIT`, `ROLLBACK` | `Read` | `[Reader]`, `[Writer]`, `[Admin]`, `[Owner]` |
| `INSERT`, `UPDATE`, `DELETE` | `Write` | `[Writer]`, `[Admin]`, `[Owner]` |
| Migrations, `CREATE`, `ALTER` and `DROP` of collections and indexes, `BACKUP`, `VERIFY DATABASE`, `ARCHIVE WAL`, `PLAN WAL ARCHIVE RETENTION` | `DDL` | `[Admin]`, `[Owner]` |
| `GRANT … ON DATABASE`, `REVOKE … ON DATABASE`, `LIST GRANTS ON DATABASE` | `UserAdmin` on that database | `[Owner]` on that database, or a server-wide `[Owner]` |
| `CREATE`, `ALTER` and `DROP` of users and roles, `LIST USERS`, a `GRANT` or `REVOKE` without `ON DATABASE` | `UserAdmin` on the server | `sa`, or `[Owner]` granted without `ON DATABASE`, which applies to every database |
| `FROM [Mnemic].[Health]` on a connection bound to no database, a server plugin's statements that read the whole server's state, and on any database `LIST QUERIES` and a read of the session, activity and health views ([rules](MqlReference/auth-admin.md#rules)) | `ServerMonitor` | `sa`, or a role of your own with `SERVER_MONITOR` or `SERVER_OPERATOR`, granted without `ON DATABASE` |
| `ALTER ENGINE RESUME`, `ALTER ENGINE SET ADMISSION`, `ALTER ENGINE SET SLOWQUERY`, and a server plugin's statements that change how the server runs | `ServerOperator` | `sa`, or a role of your own with `SERVER_OPERATOR`, granted without `ON DATABASE` |
| `CREATE DATABASE`, `DROP DATABASE`, `REOPEN DATABASE`, every `RESTORE`, `BACKUP SERVER`, `APPLY WAL ARCHIVE RETENTION`, `ALTER SERVER ROTATE CERTIFICATE`, `ALTER SERVER HOLD FORMAT LEVEL`, `ALTER SERVER RELEASE FORMAT LEVEL` | `ServerAdmin` | `sa` alone |
| A user or role statement that gives, changes or takes away `ServerMonitor` or `ServerOperator` ([server permissions](MqlReference/auth-admin.md#server-permissions)) | `ServerAdmin` | `sa` alone |

Grant the user the role it needs on the database, such as `GRANT [Admin] TO [shop_migrator] ON DATABASE [shop]`, or run the statement as a user that holds it. An `[Owner]` of one database grants and revokes roles on it, and creates no user: that needs `GRANT [Owner] TO [<user>]`, without `ON DATABASE`. A grant takes effect at the session's next statement ([users and roles](MqlReference/auth-admin.md)).

A connect fails with `INSUFFICIENT_PRIVILEGE` too when a user other than `sa` names a database that does not exist, since only `sa` creates a database by connecting to it ([databases](MqlReference/databases.md)). Check the database's name in the URL.

### Sign-ins and statements fail with `AUTHORIZATION_STATE_UNKNOWN`

A change of the users, roles or grants failed in a way only the recovery of the server's own database settles, such as a write fault of that database while the change committed ([`WAL_FLUSH_FAILED`](#writes-return-wal_flush_failed)). Until then the server cannot tell what each session may do. It refuses every sign-in, and every statement of a session other than `sa`'s, with [`AUTHORIZATION_STATE_UNKNOWN`](MqlReference/errors.md#authorization_state_unknown), class `Transient`, and logs a warning under that code that begins `The authorization state is unknown`. Sessions of `sa` that are open keep working. So does a statement a server plugin adds that needs no permission ([users and roles](MqlReference/auth-admin.md#roles-and-permissions)).

1. Keep an open `sa` session if there is one: no new sign-in succeeds, including `sa`'s.
2. Correct the fault the server logged before the warning.
3. Restart the server. Its own database reopens, and its recovery decides whether the change committed. Check with `LIST USERS` or `LIST GRANTS`, and make the change again if it did not.

### Readiness is false

`/health/live` can stay healthy while `/health/ready` answers `503`. Readiness is false while the listener shuts down or while the server's own database is quarantined. A quarantined user database affects that database alone ([health](MqlReference/health.md#a-fault-belongs-to-the-engine-that-owns-it)).

1. Read the [server log](configuration.md#standalone-server-log), `/metrics` and `[Mnemic].[Health]`.
2. Keep the first failure's evidence before anything restarts the server. A restart in a loop destroys it.

## Server start

### Server exits with configuration code 2

The server writes why it refuses its configuration to standard error, in a line that begins `Invalid server configuration:`. It writes that line before any listener starts, unless a plugin refused its setting as a server plugin reopened the server's own database or while the server ran (the last two causes below). `docker compose logs mnemic` shows it, and `docker run --rm ghcr.io/mnemic/mnemic:1 --help` lists every argument and variable.

To see whether a setting is refused without starting the server, run the same command with `--check-config`, such as `docker compose run --rm mnemic --check-config`. It creates no directory and takes no lock, so it passes the causes below that only a start finds, such as a data directory another server holds ([check a configuration](configuration.md#check-a-configuration)). The common causes are:

- a missing or empty root password, or both password sources set;
- a secret file the server cannot read;
- an invalid TLS mode or certificate;
- an argument given twice, or the same port for the database and diagnostics listeners;
- an invalid admission byte count;
- a setting a loaded plugin refuses, such as `MNEMIC_VAMANA_PAGE_CACHE_BYTES` ([plugin settings](configuration.md#what-the-server-leaves-at-its-defaults)), or a `MNEMIC_MAX_COMMIT_CHANGESET_BYTES` smaller than twice the part of a transaction's changes a plugin takes at a time ([locks and commits](configuration.md#locks-and-commits));
- a data directory or spill directory the server cannot create or write ([permission or read-only filesystem failure](#permission-or-read-only-filesystem-failure));
- a data directory another server holds ([the data directory is in use](#the-data-directory-is-in-use));
- a data directory whose lock file another program keeps open, on Windows ([another program keeps a lock file open](#another-program-keeps-a-lock-file-open));
- a data directory whose file locks cannot be verified ([the data directory's file locks cannot be verified](#the-data-directorys-file-locks-cannot-be-verified));
- a storage key that does not fit the data directory ([the server exits with `ENCRYPTION_DOWNGRADE`, `ENCRYPTION_KEY_REQUIRED` or `ENCRYPTION_KEY_MISSING`](#the-server-exits-with-encryption_downgrade-encryption_key_required-or-encryption_key_missing));
- an archive key that does not fit the WAL archive ([the server exits with `WAL_ARCHIVE_PROTECTION_UNSUPPORTED` or `WAL_ARCHIVE_KEY_MISSING`](#the-server-exits-with-wal_archive_protection_unsupported-or-wal_archive_key_missing));
- a setting a plugin refused as a server plugin reopened the server's own database, after which the server stopped in order without waiting for plugins to prepare for the stop. A `fail` line under `MASTER_DATABASE_REOPEN_FAILED` in the [server log](configuration.md#standalone-server-log) carries the refusal, and the line on standard error says what to fix. `--check-config` opens no database, so it does not find a setting a plugin reads only as a database opens.
- a setting a plugin refused while the server ran, after which the server stopped in order without waiting for plugins to prepare for the stop. A `fail` line under `PLUGIN_STOP_REQUESTED` in the [server log](configuration.md#standalone-server-log) names the plugin, and the line on standard error says what to fix. `--check-config` does not find it, because the plugin read the setting only once it ran.

### The data directory is in use

The server exits with code `2` when another Mnemic server holds its data directory. It prints `Invalid server configuration: the data directory '/data' is in use by another Mnemic server (one server per data directory).`

One server runs per data directory ([data directory](operations.md#data-directory)). Find the other server, such as a second container that mounts the same volume (`docker ps -a`), and stop it, or give each server a volume of its own. A server that crashed or was killed holds nothing, so never delete `mnemic.lock` to start one.

On Windows, another program that keeps `mnemic.lock` open can also stop a server from starting, with a message of its own ([another program keeps a lock file open](#another-program-keeps-a-lock-file-open)).

### The data directory's file locks cannot be verified

The server exits with code `2` when the file system of its data directory does not enforce file locks. It prints a line that begins `Invalid server configuration: the data directory '/data' is on a file system whose file locks cannot be verified` and names `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true`.

A file system without file locks does this, and so does a server started with `DOTNET_SYSTEM_IO_DISABLEFILELOCKING=1`. Move the data directory to a local disk or a container volume ([data directory](operations.md#data-directory)).

To run on that file system anyway, set `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true`. Nothing then stops a second server from opening the same files and corrupting them, and the server logs a warning that says so at every start.

### Another program keeps a lock file open

On Windows, a virus scanner, an indexer or a backup agent can keep a lock file open after the server or the database released it. Most volumes, including NTFS and ReFS ones, remove the file anyway. A volume formatted FAT32 or exFAT keeps it until that program lets go. A server that starts, or a database that opens, waits up to two seconds for the program first.

A server that is still kept out exits with code `2`. It prints `Invalid server configuration: another program, such as a virus scanner, keeps the lock file of the data directory 'E:\data' open; start the server again once it lets go.`

An open of a database that is still kept out fails with [`DATABASE_FILE_IN_USE`](#an-open-fails-with-database_file_in_use). Its message is `The database file 'E:\data\shop.mnemic' cannot be opened while another program, such as a virus scanner, keeps its lock file 'E:\data\shop.mnemic.lock' open. Open it again once that program lets go of the file.`

Start the server, or open the database, again once that program lets go of the file. To keep it from happening, exclude the directory from that program, or move the directory to an NTFS or ReFS volume.

### The server exits with `ENCRYPTION_DOWNGRADE`, `ENCRYPTION_KEY_REQUIRED` or `ENCRYPTION_KEY_MISSING`

A storage key fits a data directory only from its first start ([data at rest](security.md#data-at-rest)). The server exits with code `2` when the key it is given, or the lack of one, does not fit the databases on the volume:

| It prints | Cause | Fix |
|---|---|---|
| `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is set, and the databases of the data directory '/data' are not encrypted (ENCRYPTION_DOWNGRADE). A database is encrypted only when it is created, so unset MNEMIC_STORAGE_KEY_FILE for this data directory or start the server on a new one.` | The data directory's databases were created without a storage key. | Unset `MNEMIC_STORAGE_KEY_FILE`, or start on a new data volume and restore the databases there from backups ([`ENCRYPTION_DOWNGRADE`](MqlReference/errors.md#encryption_downgrade)). |
| `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is not set, and the databases of the data directory '/data' are encrypted (ENCRYPTION_KEY_REQUIRED). Set it to the key file they were encrypted under.` | The databases are encrypted, and the server has no key. | Set `MNEMIC_STORAGE_KEY_FILE` to the key file they were encrypted under ([`ENCRYPTION_KEY_REQUIRED`](MqlReference/errors.md#encryption_key_required)). |
| `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE lists no key the databases of the data directory '/data' were encrypted under (ENCRYPTION_KEY_MISSING): they need the key '<key id>'. Keep every key a database still needs in the file, the current one first.` | The key file lacks the key the server's own database needs. | Put that key back in the file, below the first line ([`ENCRYPTION_KEY_MISSING`](MqlReference/errors.md#encryption_key_missing)). |
| `Invalid server configuration: the first key of MNEMIC_STORAGE_KEY_FILE does not fit the databases of the data directory '/data' (ENCRYPTION_KEY_CHANGE_UNFINISHED).` | A change of the storage key has not ended, and the file has a third key first. | Put one of the two keys the message names first, and keep the other below it ([`ENCRYPTION_KEY_CHANGE_UNFINISHED`](MqlReference/errors.md#encryption_key_change_unfinished)). |

A user database whose key the file lacks does not stop the start: the server serves the others, and every connect to that one fails with `ENCRYPTION_KEY_MISSING` ([rotate the storage key](security.md#rotate-the-storage-key)).

### The server exits with `WAL_ARCHIVE_PROTECTION_UNSUPPORTED` or `WAL_ARCHIVE_KEY_MISSING`

An archive key seals what a data directory writes from the start that first gives it the key ([seal the archive from the first start](wal-archiving-pitr.md#seal-the-archive-from-the-first-start)). The server exits with code `2` when the key setting does not fit the archive:

| It prints | Cause | Fix |
|---|---|---|
| `Invalid server configuration: MNEMIC_ARCHIVE_KEY_FILE is set, and the WAL archive 'file:///archive', which the databases of the data directory '/data' write, holds history written without the archive key (WAL_ARCHIVE_PROTECTION_UNSUPPORTED). An archive is sealed only from its first segment, so unset MNEMIC_ARCHIVE_KEY_FILE for this data directory or start the server on a new one.` | The archive was written without a key. | Unset `MNEMIC_ARCHIVE_KEY_FILE`, or [bring the data under the key](wal-archiving-pitr.md#bring-existing-data-under-the-archive-key) ([`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](MqlReference/errors.md#wal_archive_protection_unsupported)). |
| `Invalid server configuration: MNEMIC_ARCHIVE_KEY_FILE is not set, and the WAL archive 'file:///archive', which the databases of the data directory '/data' write, is sealed under the archive key (WAL_ARCHIVE_PROTECTION_UNSUPPORTED). Set it to the key file the archive was sealed under.` | The archive is sealed, and the server has no key. | Set `MNEMIC_ARCHIVE_KEY_FILE` to the key file the archive was sealed under. |
| `Invalid server configuration: MNEMIC_ARCHIVE_KEY_FILE lists no key the WAL archive 'file:///archive', which the databases of the data directory '/data' write, was sealed under (WAL_ARCHIVE_KEY_MISSING): it needs the key '<key id>'. Keep every key the archive still needs in the file, the current one first.` | The key file lacks a key the archive was sealed under. | Put that key back in the file, below the first line ([`WAL_ARCHIVE_KEY_MISSING`](MqlReference/errors.md#wal_archive_key_missing)). |

`MNEMIC_STORAGE_KEY_FILE` beside `MNEMIC_WAL_ARCHIVE_URI` exits with code `2` too, printing `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE and MNEMIC_WAL_ARCHIVE_URI cannot both be set: an encrypted database cannot archive its WAL, since archive verification and replay read only unprotected recovery-log frames. Unset one of them.`

### The server exits with `AUTH_AUDIT_CATALOG_SEMANTICS` on a new data volume

With audit on, a server whose data volume is new, beside the deployment's audit anchor, quarantines its own database and exits with code `3`. Its `crit` line names [`AUTH_AUDIT_CATALOG_SEMANTICS`](MqlReference/errors.md#engine-faults). It says `The committed external audit anchor records head sequence <n>, but the database tail is missing beyond signed retention floor 0.` The anchor holds a trail that the new volume lacks, which the server takes for a rollback ([audit](security.md#audit)).

- To restore the server from its backups, stage its identity on the new volume with `--restore-server` while no server runs, so its first start restores it with audit on ([restore a server whose volumes are lost](backup-restore.md#restore-a-server-whose-volumes-are-lost)). The start that restores the identity accepts the trail of its backup, which the anchor once held.
- Otherwise give the server back the data volume the anchor belongs to. A server that starts afresh on a new volume needs an anchor directory of its own, which holds no anchor yet.

### Server exits with failure code 3

The server ended on a failure at its start, while it ran or while it stopped. The failure is the last line of the [server log](configuration.md#standalone-server-log), at `crit`, with its stack.

- Where the server stopped itself on the failure of a connection, of one of its loops or of a background worker, a `fail` line under `CONNECTION_TERMINAL_FAILURE`, `SERVER_LOOP_STOPPED` or `BACKGROUND_WORKER_STOPPED` shows where and when it happened. Where it stopped itself on the failure of a server plugin's reopen of the server's own database, the `fail` line is under `MASTER_DATABASE_REOPEN_FAILED`. A `warn` line after it says that the server stops on it.
- Where a plugin asked the server to stop on a failure of its own, a `fail` line under `PLUGIN_STOP_REQUESTED` names the plugin and what to fix, with the failure's cause, and the `crit` line carries the same message. Fix what it names, then start the server again.
- Where that line says `(Failure, Immediate)`, the plugin asked the server to end at once, and the `crit` line says `The server ended at once on a failure`. The server did not close its databases. Fix what the message names, such as the disk it names, before you start the server again. The start then recovers each database from its WAL, as after a crash. When the log file was on that disk, the last lines may be missing, and the exit code still says the server ended on a failure.
- A server that keeps exiting this way on memory exhaustion needs more memory or less concurrent work, not only a restart.
- Any other exit code is the runtime's or the operating system's, such as `137` for a container killed at its memory limit.

### Permission or read-only filesystem failure

The data directory, the backup directory, the archive and the spill directory (`--spill-dir`, by default `spill` inside the data directory) must be writable by the server's user, UID `1654` in the container. A data directory or spill directory the server cannot create or write fails the start with exit code `2` before any database opens. The message names the directory and the file system's error, such as `Invalid server configuration: the data directory '/data' cannot be used: Read-only file system : '/data/mnemic.lock'`.

An archive directory the server cannot write fails the start the same way, printing `Invalid server configuration: MNEMIC_WAL_ARCHIVE_URI names 'file:///archive', whose directory '/archive' the server cannot create files in; give the server's user write access to it.`

A start warning that the spill directory's filesystem showed no working file lock means that temporary files a crash leaves there are never reclaimed. It begins `The spill directory's filesystem showed no working file lock`. Move `--spill-dir` to a file system with working locks ([configuration](configuration.md#standalone-server-arguments)).

The container's root filesystem may be read-only while `/data`, `/backups` and `/tmp` are writable. Check the user and group ids, the mount flags, free space, free inodes, quotas and the parent directories' permissions.

## Storage and recovery

### An open fails with `DATABASE_FILE_IN_USE`

The server opened a database file that another open holds, in another process or in the same one. The open fails with [`DATABASE_FILE_IN_USE`](MqlReference/errors.md#database_file_in_use) and `The database file '/data/shop.mnemic' is already open, in another process or in this one: its lock file '/data/shop.mnemic.lock' is held. One open at a time may hold a database file.`

Close the other open first. A process that crashed or was killed holds nothing, so never delete the `.lock` file to open the database.

On Windows, the open also fails with this code when another program keeps the `.lock` file open, with a message of its own ([another program keeps a lock file open](#another-program-keeps-a-lock-file-open)).

### An open fails with `DATABASE_FILE_LOCK_UNVERIFIED`

The database file lies on a file system that does not enforce file locks, so another process could open it at the same time. The open fails with [`DATABASE_FILE_LOCK_UNVERIFIED`](MqlReference/errors.md#database_file_lock_unverified) and a message that begins `The database file '/data/shop.mnemic' is on a file system whose file locks cannot be verified`.

Move the data directory to a local disk. A server that must run where it is sets `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true`, which opens every database file of its data directory without that protection and logs a warning at every start ([configuration](configuration.md#data-directory-plugins-and-log)).

### A connect fails with `DATABASE_FILE_MISSING`

The server registers the database, but its data file is gone from the data directory and no restore is staged for it. The message begins `Database 'shop' is registered, but its data file '/data/shop.mnemic' does not exist`.

The server refuses the connect, and `REOPEN DATABASE`, with [`DATABASE_FILE_MISSING`](MqlReference/errors.md#database_file_missing), class `StructuralCorruption`, and creates nothing, so no client mistakes an empty database for its data. Put the file back if it was moved. Otherwise restore a backup under the database's own catalog entry, which keeps its grants ([restore a database whose file is gone](backup-restore.md#restore-a-database-whose-file-is-gone)):

1. As `sa`, run `RESTORE DATABASE [shop] FROM '<backup>' VERIFY`.
2. From a server-level connection, run `REOPEN DATABASE [shop]`.

### A connect fails with `WAL archive writer ownership for database '<id>' is held by another process or owner`

On a server with a WAL archive, a connect to a database, or its `REOPEN DATABASE`, fails with [`WAL_ARCHIVE_WRITER_IN_USE`](MqlReference/errors.md#wal_archive_writer_in_use), class `User`. Its message is `WAL archive writer ownership for database '<id>' is held by another process or owner: its lock file '<file>' is locked. One writer at a time may hold it.` The shell prints it after `ERROR WAL_ARCHIVE_WRITER_IN_USE (User):`.

Each database writes its WAL into the archive's folder that its database id names, and one open at a time may. Another server that writes the same archive with a copy of the database holds the folder the same way. A restore gives every copy into another database an id of its own ([database identity](MqlReference/maintenance.md#database-identity)). A database file copied by hand beside the one it came from keeps that one's id, though, so the two compete for one folder. Whichever of the two opens first holds the folder, and the other fails. To recover:

1. Run `LIST DATABASE`, and find the database whose file was copied from this one's, such as `shop_copy`.
2. Drop it, such as with `DROP DATABASE [shop_copy]`, which deletes its files. The next connect opens the database again.
3. Take a new `REQUIRE PITR` base backup of the database ([take a base backup](wal-archiving-pitr.md#take-a-base-backup)). The copy may have left a timeline of its own in the database's archive folder, and a restore from the new base follows the database's own timeline.

To keep a copy beside the database, restore a backup of it into a database of its own, as a [restore drill](backup-restore.md#run-a-restore-drill) does.

### An open fails with `HEADER_MAGIC`

The database's data file is not a Mnemic database, or something overwrote both copies of its file header. The open fails with [`HEADER_MAGIC`](MqlReference/errors.md#header_magic) and a message that begins `Cannot open database: the file is not a Mnemic database`.

A file that is not a Mnemic database can fail with another code, before its header is read:

- `PAGE_FILE_ALIGNMENT` when its length is not a whole number of pages, which are 8192 bytes on the server. The message begins `Data file length`.
- `HEADER_PAGE_COUNT` when it is shorter than seven pages. The message begins `Physical file contains only` and says that the file is truncated.

The server refuses the connect, and `REOPEN DATABASE`, with class `StructuralCorruption` for each of these codes and writes nothing to the file. It logs the refusal as an error that names the database, and the other databases keep serving. To recover:

1. Check that the file, such as `/data/shop.mnemic`, is the database's own and not another file copied over it. Put the database's file back if it was replaced.
2. Otherwise restore a backup into the database, as for [`DATABASE_FILE_MISSING`](#a-connect-fails-with-database_file_missing).

### An open fails with `HEADER_FORMAT_VERSION` or `HEADER_STORAGE_LAYOUT`

The data file is a Mnemic database of another format, which this release does not read. It reads format versions `1` and `2` and storage layout `RGT1` only ([one version for each format](compatibility.md#one-version-for-each-format-and-protocol)). The open fails with [`HEADER_FORMAT_VERSION`](MqlReference/errors.md#header_format_version) or [`HEADER_STORAGE_LAYOUT`](MqlReference/errors.md#header_storage_layout). The message begins `Cannot open database: format version 3 is unsupported` or `Cannot open database: storage layout`, with the value the file holds.

No release converts a file of another format in place, and the server refuses the connect with class `StructuralCorruption`. Create the database again with this release.

1.0.0 and 1.0.1 read format version `1` only. They report `format version 2 is unsupported; exact version 1 is required` for a database a plugin that takes part in its commits, or one that applies changes to it from another database, has moved to version `2`. Open it with this release, or restore into it a backup taken before that plugin first registered or first offered the database a change.

> [!CAUTION]
> `DROP DATABASE` deletes the database's files and its grants, and cannot be undone. Copy the file off the volume first if you may need it.

1. From a server-level connection, run `DROP DATABASE [shop]` and then `CREATE DATABASE [shop]`.
2. Connect to `shop` and load its data again from the application or the source it came from.
3. Grant the database's permissions again, because the drop revoked them.

### An open fails with `HEADER_PAGE_SIZE`

The database file's header records a page size other than the 8192 bytes the server opens. The open fails with [`HEADER_PAGE_SIZE`](MqlReference/errors.md#header_page_size) and a message that begins `Cannot open database: its file header records a page size of 4096 bytes, but the engine is configured for 8192 bytes`.

The code's class is `StructuralCorruption`. A file whose length is not a whole number of the engine's pages is refused before its header is read, with `PAGE_FILE_ALIGNMENT`. The server cannot open either file, so restore the database from a backup ([back up and restore](backup-restore.md)).

### A confirmed transaction is missing after a log file was lost

After a crash, the server's log can say `The recovery log ended in a commit without its end` and name a directory beside the database's `.wal.d` directory. Normally the crash interrupted a transaction that was never confirmed, and nothing is missing.

If the last file of `.wal.d` was deleted or cut short, that transaction may have been confirmed. With the undamaged file, you can put it back until something new is written to the database. Rows that expire, temporal periods and the upkeep of views write without a user, so stop the server at once:

1. Stop the server and copy the data directory.
2. Compare the names. The last file in `.wal.d` must have the same name as the first `.wal` file in the named directory. Otherwise something new was written: restore a backup instead.
3. Copy all `.wal` files from the named directory into `.wal.d` and replace the file that is there.
4. Copy the undamaged file into `.wal.d`. It replaces a shortened one.
5. Start the server and check that the transaction is there.

With a [log archive](wal-archiving-pitr.md), the start fails with `Archive progress hash does not match the active WAL chain` when the archive already took the shortened log. Start the server without the archive setting, back up the database and [restore that backup](backup-restore.md#restore-a-database).

The server deletes the named directory at the first start after something new was written, or when a later crash interrupts another transaction. Until something is written, a stopped database is not closed cleanly: copy its `.wal` file and `.wal.d` directory with it. `RECLAIM ORPHAN PAGES` also waits for the first write.

### Writes return `WAL_FLUSH_FAILED`

A write of the WAL to disk failed, after the server accepted a commit or while the database opened ([engine faults](MqlReference/errors.md#engine-faults)). The database refuses further writes and keeps answering reads that are safe.

1. Stop writes, and keep the storage error and the database's files.
2. Correct the disk or permission fault underneath.
3. Reopen the database, so recovery verifies what reached the disk: `REOPEN DATABASE [name]` reopens a user database. A fault of the server's own database withdraws readiness, and needs a server restart, since `REOPEN DATABASE` cannot name it ([health](MqlReference/health.md#a-fault-belongs-to-the-engine-that-owns-it)). When the fault failed a change of the users, roles or grants, only `sa`'s open sessions work until then, and other sessions run only a statement a server plugin adds that needs no permission ([`AUTHORIZATION_STATE_UNKNOWN`](#sign-ins-and-statements-fail-with-authorization_state_unknown)).

Do not resume writes merely because the storage device appears writable again.

### `VERIFY DATABASE` reports corruption

**Do not restart the server.** A database with a damaged page may not open again, and the rows written since the last backup are out of reach then. A running server still reads every other page.

1. [Save the rows](#save-the-rows-of-a-damaged-collection) of each collection, those of the ones that look sound too. `[Mnemic].[Health]` names each damaged page, and the collection where the page says which it is.
2. Restore a verified backup or a point in time ([restore a database](backup-restore.md#restore-a-database), [restore during an incident](wal-archiving-pitr.md#restore-during-an-incident)), and put back from the saved rows what was written since. Keep the damaged files, the WAL and the server log.

This goes for a page that fails its checksum ([`PAGE_CHECKSUM`](MqlReference/errors.md#page_checksum), or `PAGE_AUTHENTICATION` in an encrypted database), whether `VERIFY DATABASE`, the check in the background or a query found it. It goes for [`COLLECTION_PAGES_DAMAGED`](MqlReference/errors.md#collection_pages_damaged) as well, where each page is intact and pages of one collection do not fit together. `VERIFY DATABASE` goes on to the end of its scan. Its count is evidence, not an instruction to edit the pages it names.

When a collection's row says that it is quarantined, a statement met the damage first, or the work the database does by itself after a start. That work reads the temporal collections each time, so the row can come back after a restart. [Resume its domain](MqlReference/health.md#alter-engine-resume) and run the statement again.

**After a kill or a power loss**, the start can write the whole file of an encrypted database again. It does so when the server ended as it began the log again, and for a database copied without its `.wal` file. Damaged pages stay as they are, and the database opens, unless it needs one of them to open. The log names them in a row whose message contains `was rewritten with`. See to them with the steps above.

**After a power loss while an index was being built,** the damaged page can be one of that index, which does not exist any more. Nothing uses the page, and every row is whole. Save the rows as in step 1 all the same. Then ask for the repair, and open the database again:

```sql
ALTER ENGINE RESUME 'EngineWide';
RECLAIM ORPHAN PAGES;
```

The first statement is needed only when the engine is quarantined. When `VERIFY DATABASE` reports `Healthy` after [`REOPEN DATABASE`](MqlReference/databases.md#reopening-a-database), nothing is lost, and you need no backup. The repair changes nothing when a page that is in use is damaged: the database does not open then, or the damage is reported again. Go on with step 2.

The message about the page names this way too, unless the server knows what uses the page. A page of an index that is in use looks the same to it, so try the way only when `BACKUP`, `VERIFY DATABASE` or the check in the background alone meets the page, and no query does.

### `VERIFY DATABASE` finds rows that only an index reaches

`UnreachedRows` counts rows that an index finds and reading the whole collection does not, and rows on a page where no read looks for them. The message says which. A query that reads the whole collection leaves them out, and so does `COUNT(*)`. The rows are in the file. `[Mnemic].[Health]` names the collection:

```sql
FROM [Mnemic].[Health]
WHERE [Code] = 'COLLECTION_ROWS_UNREACHED'
SELECT [Domain], [Message];
```

**Create and drop no index of the collection, change no schema of it, and do not run `RECLAIM ORPHAN PAGES`.** Each of them can lose the rows for good. [Save the rows](#save-the-rows-of-a-damaged-collection) instead.

### Save the rows of a damaged collection

This is what to do whatever is damaged, unless `VERIFY DATABASE` says to drop an index and create it again. The messages in `[Mnemic].[Health]` have the same steps. Nothing here writes to the database, so none of it loses a row that can still be read.

**Repair nothing in place.** An index built again from rows that are older, lost or out of reach makes that final. So does a schema change.

1. **Stop writing to the database, and do not restart it yet, since it may not open again.** An open that has to read a collection's pages, as the first one after a restore, fails when they do not fit together.
2. **Copy its files:** the database's file, the one that ends in `.wal`, the directory that ends in `.wal.d`, and the one that ends in `.key-change`, if there is one ([restore a database](backup-restore.md#restore-a-database)). The server can go on running.
3. **Read the rows, past whatever is damaged, and save them:**

   ```sql
   SET read_past_damage = 'ON';
   FROM [Shop].[Orders];
   ```

   With [the setting](MqlReference/maintenance.md#set-show-and-reset), the query takes the rows from every page the file has for the collection, whatever the links between the pages and the indexes say, and passes over what it cannot read. It takes a user with `Ddl` beside `Read`, such as `sa`, and the connection only reads while the setting is on. The [shell](shell.md) writes them to a file:

   ```sh
   mnemic-shell \
     -d shop \
     --format ndjson \
     -c "SET read_past_damage = 'ON'" \
     -c "FROM [Shop].[Orders]" \
     > orders.ndjson
   ```

   If a statement answers [`ENGINE_QUARANTINED`](MqlReference/errors.md#engine_quarantined), resume the domain that [`[Mnemic].[Health]`](MqlReference/health.md) shows, and run it again.

4. **Then restore a backup, or make a new database:**

   - **A backup** from before the damage is whole, and lacks what was written since. Compare the saved rows with it by their keys, and write the differences.
   - **A new database** needs everything the old one had. Save the rows of every other collection the same way. [`SCRIPT MIGRATION`](MqlReference/migrations.md#script-migration) gives the statements that make the schema, its indexes among them. Load a collection that others refer to before those.

   The shell and Studio write such a file and do not read one. Each line of it is one row, a JSON object with the row's fields and `Meta`, which is no field of the collection. Insert them with a program: an `INSERT` with parameters takes the values as they are ([clients](Clients/README.md)).

Look at the saved rows before you use them:

- **Older rows.** A disk that lost a write has the page as it was before it. The query gives each row in the newest state the file still has. That can be an older state, and a row that was deleted since can be back. Where something in the file shows it, `[Meta].[ValidTo]` is not `NULL`: the row was changed or deleted by then at the latest, unless an index that says so is damaged itself. Other current rows have none, except for a version of a temporal collection that has an end still to come. With the setting on, this finds them:

  ```sql
  FROM [Shop].[Orders]
  WHERE [Meta].[ValidTo] IS NOT NULL;
  ```

  Compare those rows with the backup. When the disk lost the changes to the indexes too, nothing in the file shows that a row is older.
- **Two rows with one key.** The one whose `[Meta].[ValidTo]` is `NULL` is the newer state. Where it is `NULL` for both, nothing in the file says which is newer, or a damaged index let the second row in under the key. `[Meta].[CreatedAt]` says when each was written, unless a statement gave a `CREATEDAT` of its own. Do not go by `[Meta].[Revision]`: a row that was deleted and inserted again starts at 1.
- **A temporal collection** gives its current rows. Save the earlier versions as well, since a backup lacks those written after it. With the setting on, `IN BETWEEN` gives every version the file still has:

  ```sql
  FROM [Shop].[Prices]
  IN BETWEEN '0001-01-02' AND '9999-12-31';
  ```

  `[Meta].[ValidFrom]` and `[Meta].[ValidTo]` say when each was valid. To put versions back, insert them in the order of `[Meta].[ValidFrom]`, each with its `VALID FROM`, `TO` and `CREATEDAT` ([INSERT](MqlReference/dml.md#insert)). Where a disk lost that a row was deleted, its last version has no end, and nothing shows it. `LAST PER` is refused while the setting is on.

### `VERIFY DATABASE` reports a damaged index

`DamagedIndexes` counts the indexes that disagree with the rows of their collection. The database keeps serving. But a query that uses such an index can leave out rows or fail, and a damaged `UNIQUE` index can let a duplicate in. `[Mnemic].[Health]` names each one and says what to do:

```sql
FROM [Mnemic].[Health]
WHERE [Code] = 'INDEX_ENTRIES_DISAGREE'
SELECT [Domain], [Message];
```

The message says one of two things:

- **Drop the index and create it again.** The check has then found the rest of the collection sound: its pages, each row, their number and the primary key's index. Where the index differs from rows, it was last written before them, so it is the older side. Nothing shows that a row is older or lost.
- **Repair nothing in place.** Something else of the collection is damaged too, the index is the primary key's, which leads to each row, or the index can be the side that is right. A disk that lost what one checkpoint wrote leaves several pages as they were before it. Rows that were deleted are back then, others are older or lost, and the index is all that says so. Built again from those rows, it would hide that for good. [Save the rows](#save-the-rows-of-a-damaged-collection).

**An index that the message has you create again** is built from the rows:

1. [Back up the database](backup-restore.md#back-up-a-database).
2. Read its definition from [`[Mnemic].[Indexes]`](MqlReference/system-collections.md#mnemicindexes):

   ```sql
   FROM [Mnemic].[Indexes] WHERE [CollectionName] = '[Shop].[Lines]';
   ```

3. Drop the index and create it again in one migration, with the same `UNIQUE`, `INCLUDE`, `WHERE` and expiry. `BEGIN MIGRATION` takes the database's schema level. When the number is another one, it fails with [`SCHEMA_LEVEL_MISMATCH`](MqlReference/errors.md#schema_level_mismatch) and names the right one. Other sessions' writes to the collection wait until the migration commits, and reads go on ([offline index statements](MqlReference/indexes.md#offline-index-statements-hold-writes)):

   ```sql
   BEGIN MIGRATION 1;
   DROP INDEX ON [Shop].[Lines] ([OrderId]);
   CREATE INDEX ON [Shop].[Lines] ([OrderId]) INCLUDE ([Quantity]);
   COMMIT MIGRATION;
   ```

4. If a `CREATE UNIQUE INDEX` fails there with [`UNIQUE_VIOLATION`](MqlReference/errors.md#unique_violation), the migration ends and changes nothing. Two rows have one value then: the old index let the second in, or one of them is older or was deleted since. [Save the rows](#save-the-rows-of-a-damaged-collection), and compare the two with the backup.

   If you find that both are right, do the migration again, and between the `DROP INDEX` and the `CREATE UNIQUE INDEX` give each row a value of its own, by its primary key. This finds each value that more than one row holds, once the index is dropped:

   ```sql
   FROM [Shop].[Lines]
   GROUP BY [Code]
   HAVING [Count] > 1
   SELECT [Code], COUNT(*) AS [Count], MIN([Id]) AS [First], MAX([Id]) AS [Last];
   ```

   On a temporal collection earlier versions of the rows hold the value too, and no update changes those. Create the index without `UNIQUE` there.

An online `ALTER INDEX … INCLUDE` that completes also builds the index again from the rows. An offline `DROP INCLUDE` copies the entries of the old index, so it does not.

Afterwards:

1. Run `VERIFY DATABASE` again. Once it answers `Healthy`, the rows of `[Mnemic].[Health]` for what it had found are gone.
2. Look for rows that a write passed over. An `UPDATE`, a `DELETE` or an `ON REMOVE Cascade` finds its rows through an index too. One that cascaded through the damaged index can have left rows whose parent is gone:

   ```sql
   FROM [Shop].[Lines]
   WHERE [OrderId] IS NOT NULL
     AND NOT EXISTS (FROM [Shop].[Orders] WHERE [Id] = [Shop].[Lines].[OrderId]);
   ```

   An `UPDATE` or a `DELETE` that searched by the index's fields while it was damaged can be run again.

### Every write fails with `FSM_PAGE_NOT_FREE` after a crash on 1.0.0 or 1.0.1

In Mnemic 1.0.0 and 1.0.1, a crash can leave the database's list of free pages naming pages that are in use. Later releases do not have this defect, and they correct the list of a database that has it.

- **What you see:** the server restarts after a crash, a kill or a power loss, and reads usually work. The first write that needs a new page fails with [`FSM_PAGE_NOT_FREE`](MqlReference/errors.md#fsm_page_not_free), and every statement after it with [`ENGINE_QUARANTINED`](MqlReference/errors.md#engine_quarantined). `ALTER ENGINE RESUME` and a reopen only lead to the next failure. `VERIFY DATABASE` reports `Healthy`.
- **When it can have happened:** as the server stopped, or shortly before, writes were filling pages that a delete or a dropped collection had freed, or an index was built, changed or dropped.
- **What is safe:** every row, as long as nobody runs `SHRINK`.

**Do not run `SHRINK` on 1.0.0 or 1.0.1 after such a stop**, whether a write has failed yet or not. It can cut pages in use off the file, and the database may then never open again.

1. Upgrade the server ([upgrade](upgrade.md#upgrade-the-server)). The database takes writes again with no further step.
2. To get back the space the crash left in use, run [`RECLAIM ORPHAN PAGES`](MqlReference/maintenance.md#reclaim-orphan-pages) in the database after the upgrade, never before it ([why](#a-query-that-reads-a-whole-collection-misses-rows-on-100-or-101)), then reopen it:

   ```sql
   RECLAIM ORPHAN PAGES;
   REOPEN DATABASE [shop];
   ```

**Until you can upgrade:** stop the server cleanly, which alone rules this out, and build indexes in a migration, without `ONLINE = ON`. A crash during an online build leaves such pages far more often.

**If `SHRINK` ran on 1.0.0 or 1.0.1 after such a stop,** it can have cut a page in use off the file. The upgrade does not bring that page back, and `VERIFY DATABASE` reports `Healthy` without it. What you see depends on what the page held:

- **Rows:** a query that reads them fails with `Page ID must be in the logical range`. After the next restart, so also after the upgrade, the database does not open. The error is usually [`DATA_CHAIN_LINK_RANGE`](MqlReference/errors.md#data_chain_link_range), or [`DATA_CHAIN_STALE_REFERENCE`](MqlReference/errors.md#data_chain_stale_reference) or [`CATALOG_PAGE_OWNERSHIP`](MqlReference/errors.md#catalog_page_ownership) once the file has grown again. Restore a backup from before that `SHRINK` ([restore a database](backup-restore.md#restore-a-database)).
- **A part of an index:** the database opens, and every row is there. A statement that looks for some of the values through the index never ends on 1.0.0 and 1.0.1. After the upgrade it fails with [`BTREE_PAGE_PAST_END`](MqlReference/errors.md#btree_page_past_end), and `VERIFY DATABASE` finds the index. Once the file has grown again, a statement can fail with [`BTREE_PAGE_TYPE_MISMATCH`](MqlReference/errors.md#btree_page_type_mismatch) or [`BTREE_PAGE_OWNER_MISMATCH`](MqlReference/errors.md#btree_page_owner_mismatch) instead. Upgrade, run `VERIFY DATABASE`, and do what [its message says](#verify-database-reports-a-damaged-index): drop the index and create it again, or, for the primary key's, save the rows.

Only such a statement shows that an index lost a part. If the database still opens after a restart, drop each index and create it again once.

### A restored database does not open after a crash on 1.0.0 or 1.0.1

In Mnemic 1.0.0 and 1.0.1, a crash soon after a restore can leave a database that does not open any more, or one whose indexes miss rows. Later releases do not have this defect, and they open a database that has it.

- **Who is affected:** a database that was restored from a backup and has not been closed in order since.
- **When it can have happened:** at a crash, a kill or a power loss after the first open of the restored database. The danger ends when the database is next closed in order. Many writes can end it too, but time alone never does.
- **What you see:** one of these, whenever the server starts again:
  - The database does not open. The error is [`CATALOG_METADATA_CORRUPT`](MqlReference/errors.md#catalog_metadata_corrupt) and says that two indexes `both claim non-empty root page`. A backup taken in that time can fail to open in the same way, although its `RESTORE` was accepted.
  - The database opens, and queries miss rows that were written after the restore. That takes a crash within about a second of the first open.
- **What is safe:** every row. Only indexes are damaged.

1. Upgrade the server ([upgrade](upgrade.md#upgrade-the-server)). A database, or a backup, that did not open now opens, and the open builds every index again from the rows. [`[Mnemic].[Health]`](MqlReference/health.md) names each index that had lost its place, with the code [`INDEX_ROOT_SHARED`](MqlReference/errors.md#index_root_shared). There is nothing more to do for that database.
2. If the database opened after the crash without the upgrade, check it after the upgrade:

   ```sql
   VERIFY DATABASE;
   ```

3. If `Status` is `Healthy`, no index is damaged. Otherwise do what `[Mnemic].[Health]` says of each damaged index ([`VERIFY DATABASE` reports a damaged index](#verify-database-reports-a-damaged-index)).

**Until you can upgrade:** after every restore, close the database in order once before anything writes to it. Run `REOPEN DATABASE` a second time, right after the one that installs the restore:

```sql
RESTORE DATABASE [shop] FROM '/backups/shop.mnemic' VERIFY;
REOPEN DATABASE [shop];
REOPEN DATABASE [shop];
```

Stopping the server in order and starting it again does the same. After `RESTORE SERVER`, do that once more too: the server's own database is restored in the same way, although it is not known to have been damaged. `BACKUP`, `VERIFY DATABASE` and waiting do not help.

### A query misses rows after a crash on 1.0.0 or 1.0.1

In Mnemic 1.0.0 and 1.0.1, a crash can damage an index in two ways. Later releases do not have these defects, but a database keeps an index that was damaged before its upgrade.

- **Who is affected:** a database whose server was ended by a crash, a kill or a power loss, after one of these. The danger lasts until the server next stops cleanly, however long that takes:
  - **The first writes to a new collection.** A transaction added its first rows and deleted one of them again, and its `COMMIT` failed with [`WRITE_CONTENTION`](MqlReference/errors.md#write_contention). That is common when several sessions write to new collections at once. Every index you created on the collection opens empty.
  - **An online include change.** Rows were written while `ALTER INDEX … INCLUDE … WITH (ONLINE = ON)` ran. The index it changed can miss rows, or hold entries of rows that are gone. After a statement that completed, the index is safe.
- **What you see:** a query that uses the index leaves out rows the collection holds, with no error. A `UNIQUE` index can have let a duplicate in, or refuses a value that no row holds any more. A query that meets the old entry of a row that was deleted or changed fails with [`INDEX_POINTER_INVALID`](MqlReference/errors.md#index_pointer_invalid), and every statement after it with [`ENGINE_QUARANTINED`](MqlReference/errors.md#engine_quarantined).
- **What is safe:** no row is lost, and the primary key finds every row. But a write finds its rows through an index too, so an `UPDATE`, a `DELETE` or an `ON REMOVE Cascade` can have passed over a row that the damaged index left out.

`VERIFY DATABASE` of 1.0.0 and 1.0.1 checks pages alone and reports `Healthy`. The one of later releases compares every index with its rows and finds each damaged index. First make sure that [no row of the collection is missing from a query of all of it](#a-query-that-reads-a-whole-collection-misses-rows-on-100-or-101), since a rebuilt index leaves out what such a query misses. Then:

1. Upgrade the server first ([upgrade](upgrade.md#upgrade-the-server)). The first open of the database builds some of these indexes again by itself: those that are still empty, on fields that are `NOT NULL`, without a `WHERE`.
2. If a statement answers `ENGINE_QUARANTINED`, resume the domain that [`[Mnemic].[Health]`](MqlReference/health.md) shows, or the next steps are refused too:

   ```sql
   ALTER ENGINE RESUME 'PageStore{[Shop].[Lines]}';
   ```

3. Check every database. The databases keep serving meanwhile:

   ```sql
   VERIFY DATABASE;
   ```

4. If `Status` is `Healthy`, no index is damaged. Otherwise build each damaged index again, and look for rows that a write passed over ([`VERIFY DATABASE` reports a damaged index](#verify-database-reports-a-damaged-index)).

**Until you can upgrade:**

- Write the first row of each new collection from one session, in a statement of its own, before other sessions use it.
- Change an index's `INCLUDE` fields in a migration, without `ONLINE = ON`. An offline change loses no entry of the index, whenever the server stops.

### A query that reads a whole collection misses rows on 1.0.0 or 1.0.1

In Mnemic 1.0.0 and 1.0.1, `DEFRAGMENT`, `SHRINK` and the server's own background compaction can leave rows of a collection where only its indexes find them. Later releases do not have this defect, but a database keeps such rows as they are after its upgrade.

- **When it can have happened:** compaction moved the last page of a collection at the moment a transaction that had inserted rows into it committed, and that `COMMIT` failed. Compaction itself can make it fail, with [`TX_CONFLICT_FWW`](MqlReference/errors.md#tx_conflict_fww). It takes a moment that rarely comes, more often beside `SHRINK` or a plugin that observes commits. A temporal collection is not affected.
- **What you see:** a query by the primary key or through another index finds the rows. A query that reads the whole collection leaves them out. Rows written after it until the next restart are missing in the same way.
- **What hides it:** until the server restarts, `SELECT COUNT(*)` without a condition still counts the missing rows. `VERIFY DATABASE` of 1.0.0 and 1.0.1 says `Healthy`. Use the check below instead of either.
- **What is safe:** the rows are in the file, and `DEFRAGMENT`, `SHRINK`, a restart and a backup keep them.

**Do none of these before the rows are back:**

- `RECLAIM ORPHAN PAGES` frees their pages and loses them for good. Later releases refuse to free them.
- A schema change that writes the rows again, such as `ALTER COLLECTION … ADD FIELD`, loses them for good.
- `CREATE INDEX` and `REFRESH MATERIALIZED VIEW` read the whole collection, so what they build leaves the rows out.

To find such rows, compare how many a query of the whole collection finds with how many the primary key finds. Check every collection this way, on the running server or after a restart, and before you upgrade or change anything:

```sql
BEGIN TRANSACTION;
FROM [Shop].[Orders] SELECT COUNT([Id]) AS [N];
FROM [Shop].[Orders] WHERE [Id] >= 0 SELECT COUNT(*) AS [N];
ROLLBACK;
```

- **The first count** names the primary key, `COUNT([Id])` and not `COUNT(*)`, so that the server reads the collection itself.
- **The second** has a condition on the primary key that every row meets. `[Id] >= 0` is one where no key is negative.
- **The transaction** makes both count the same rows, whatever other sessions write meanwhile.

If the second number is higher, upgrade the server first ([upgrade](upgrade.md#upgrade-the-server)), which backs up the database's files, and open the database. `VERIFY DATABASE` then finds the same rows in every collection at once: it answers `Corrupt` with the number of them in `UnreachedRows`. [Save the rows](#save-the-rows-of-a-damaged-collection) and load them into a new database: the read there finds every one of them.

### A healthy database stops with `DOC_SPILL_CORRUPT` on 1.0.0 or 1.0.1

In Mnemic 1.0.0 and 1.0.1, a statement can fail with [`DOC_SPILL_CORRUPT`](MqlReference/errors.md#doc_spill_corrupt) although nothing is damaged, and the database then refuses every statement with [`ENGINE_QUARANTINED`](MqlReference/errors.md#engine_quarantined). Later releases do not have this defect.

- **When it happens:** a statement inside `BEGIN TRANSACTION`, or an online `CREATE INDEX` or `ALTER INDEX`, reads a row too long for one page while another session updates or deletes that row. The more sessions write long rows, the sooner it comes.
- **What it leaves behind:** nothing. No row is lost, and the database runs again once it is reopened.

Find out whether the damage is real before you restore a backup:

1. Restart the server, which reopens the database.
2. Read every row of the collection the message names, outside a transaction, and check the database:

   ```sql
   FROM [Shop].[Orders];
   VERIFY DATABASE;
   ```

3. If both succeed, the database is healthy. [Upgrade the server](upgrade.md#upgrade-the-server). If the read fails with `DOC_SPILL_CORRUPT` again, the damage is real, and you need the [backup](backup-restore.md#restore-a-database).

### A read fails with `SNAPSHOT_TOO_OLD`

A transaction's read fails with [`SNAPSHOT_TOO_OLD`](MqlReference/errors.md#snapshot_too_old), class `Conflict`, when later commits needed the history its snapshot held. The shell prints a message that begins `ERROR SNAPSHOT_TOO_OLD (Conflict): The snapshot at commit sequence <n> is too old: a later commit needed the history it held`. It ends `Retry the transaction; a new one reads a new snapshot.`

Every transaction reads one snapshot ([what a server transaction gets](MqlReference/transactions.md#what-a-server-transaction-gets)), and the server keeps the history open snapshots need within one budget, `MNEMIC_SNAPSHOT_HISTORY_BYTES` ([configuration](configuration.md#standalone-server-environment)). A commit that would carry the history past the budget revokes the oldest snapshots instead, and the writer commits. By statement:

| Statement | When it fails | Fix |
|---|---|---|
| A read inside `BEGIN TRANSACTION` … `COMMIT` | The transaction stayed open while other sessions committed more than the budget holds. | Retry the whole transaction, which reads a new snapshot. Keep transactions short: read, decide and write, then commit. |
| A long read, such as a large `FROM` streamed to a slow client | The read ran while commits filled the budget. | Retry it. Page through the rows with `WHERE` on a key instead of one long read. |
| Any read, often | The budget is too small for the workload. | Raise `MNEMIC_SNAPSHOT_HISTORY_BYTES`, within the memory the server has. |

Every client retries a `Conflict` transaction it runs through its retry helper ([retrying transactions](Clients/conventions.md#retrying-transactions)).

### Query spills or is rejected

Read the admission metrics and `[Mnemic].[Capabilities]`. The server shares one bounded memory budget across all databases, and a query that cannot get its share fails with [`RESOURCE_PRESSURE`](MqlReference/errors.md#resource_pressure). Reduce concurrency or the state one query holds, add an index, or page through results. Otherwise raise the admission budget: `sa` runs `ALTER ENGINE SET ADMISSION (MaxBytes = <bytes>)` while the server runs, and the server keeps it across restarts ([tuning admission watermarks](MqlReference/health.md#tuning-admission-watermarks--alter-engine-set-admission)). `MNEMIC_ADMISSION_MAX_BYTES` sets it at the start ([memory settings](configuration.md#memory-settings)). A budget above the process's or the container's real memory is not safe.

## Backups and permissions

### A backup fails with `BACKUP_DIRECTORY_NOT_FOUND`

`BACKUP TO` or `BACKUP SERVER TO` fails with [`BACKUP_DIRECTORY_NOT_FOUND`](MqlReference/errors.md#backup_directory_not_found), class `User`, when the directory it names does not exist. For a misspelt `BACKUP TO '/backup/shop.mnemic'`, the message is `The backup directory '/backup' does not exist. A backup never creates its directory: create it, mount its volume, or name a directory that exists.`

A backup writes only into a directory that exists, so a misspelt path or a volume the container did not mount fails before anything is written. To fix it:

1. Check the path in the statement against the directory the server sees. In a container, that is the path inside the container, such as `/backups`.
2. If the directory is a volume, start the container again with it mounted, as the compose file in [installation](installation.md#run-the-server) mounts `mnemic-backups` at `/backups`.
3. Otherwise create the directory, owned by the server's user, and run the backup again.

Related: [BACKUP](MqlReference/maintenance.md#backup) and [back up the server identity](backup-restore.md#back-up-the-server-identity).

### A backup fails with `BACKUP_DIRECTORY_UNWRITABLE`

`BACKUP TO` or `BACKUP SERVER TO` into a directory that exists but that the server's user cannot write fails with [`BACKUP_DIRECTORY_UNWRITABLE`](MqlReference/errors.md#backup_directory_unwritable), class `User`, before anything is written. Its message is `The backup directory '/backups' exists, and the server's user cannot write it. Give that user write access to it, mount it writable, or name a directory it can write.`

1. Check who owns the directory inside the container: `docker compose exec mnemic ls -ld /backups`. The server runs as UID `1654`.
2. A named volume mounted at `/backups`, as the compose file in [installation](installation.md#run-the-server) mounts `mnemic-backups`, belongs to that user, since the image gives the directory to it.
3. For a directory of the host, make it the user's before you mount it, such as `sudo install -d -o 1654 -g 1654 /srv/mnemic-backups`, and mount it without `:ro`.

### Restore is rejected

A restore refuses a backup it cannot verify, before it stages anything, and the database keeps serving what it held:

| Message | Code | Fix |
|---|---|---|
| `RESTORE names a backup that does not exist: '/backups/missing.mnemic'.` | [`BACKUP_NOT_FOUND`](MqlReference/errors.md#backup_not_found) | Check the path the server sees, inside the container. |
| `RESTORE verification failed: The backup '/backups/shop.mnemic' has no manifest '/backups/shop.mnemic.manifest.json'; a file backup is restored only with the manifest written beside it.` | [`BACKUP_INVALID`](MqlReference/errors.md#backup_invalid) | Put the manifest back beside its backup. Keep each backup and its manifest together. |
| `RESTORE verification failed: The backup is a bare database image, and an engine with an archive protector restores only backups sealed under its archive key; open the image as a database under the protector and back it up to seal it.` | [`BACKUP_INVALID`](MqlReference/errors.md#backup_invalid) | The server has an archive key, and the backup was written without one. Restore a sealed backup ([encrypted backups](backup-restore.md#encrypted-backups)). |
| `The archive key 'archive-1' is unavailable: the archive key file lists no key with that id. Add the key back to the key file, as a previous key if another now seals, to open what it sealed.` | [`WAL_ARCHIVE_KEY_MISSING`](MqlReference/errors.md#wal_archive_key_missing) | Add the key that sealed the backup to the key file, below the first line. Then recreate the server's container, which reads the file only at its start: `docker compose up --detach --wait --force-recreate mnemic`. |
| `The backup '/backups/shop.mnemic' is sealed under the archive key 'archive-1' with AES-256-GCM-HKDF-CHUNKED-v1, and MNEMIC_ARCHIVE_KEY_FILE is not set, so the server has no archive key to open it. Set MNEMIC_ARCHIVE_KEY_FILE to a key file that lists that key, and start the server again.` | [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](MqlReference/errors.md#wal_archive_protection_unsupported) | Give the server the key file that sealed the backup ([encrypted backups](backup-restore.md#encrypted-backups)). |

A backup that differs from its manifest in length, in a page or in its page size fails with `BACKUP_INVALID` too. So does one that `does not open as a database`: its bytes are as they were written, and the message names what is damaged in them. Restore an earlier backup. A restore also refuses an old WAL beside a restored database, a WAL archive whose lineage is broken, a point in time beyond what the archive covers, and too little room to stage the copy. Restore to a fresh path, or stage through `RESTORE … VERIFY`, and never put the old database's `.wal` beside a copied backup.

## Cluster problems

Available in: **Mnemic Enterprise**, license capability `cluster`.

Search the page that fits what you have in hand. Each finds an entry by its exact number or code.

- [Health reasons](Clustering/health.md) — a server reports that it is degraded or unhealthy, with a code such as `NO_LEADER`.
- [Cluster events](Clustering/events.md) — the server's log shows an entry with a number, such as `event=1762`.
- [Repair a server that stopped](Clustering/recovery.md) — a server applies no more changes, or its disk is full or does not answer.
- [Cluster errors](Clustering/errors.md) — a statement failed with a code of the cluster, such as `NO_LEADER` or `LEADERSHIP_CHANGED`.

## Requesting support

Ask for support at [support@mnemic.io](mailto:support@mnemic.io). Include:

- the exact Mnemic version, which `docker compose exec mnemic dotnet Mnemic.Server.dll --version` prints, and the image's digest;
- the client, its package version and its language's runtime, such as .NET 11, Node.js 24 or CPython 3.13, and the operating system, architecture, file system and deployment;
- the statement or call, what you expected, what happened, and the error's code;
- the server log with its secrets removed, and the output of `/health/ready`, `/metrics` and `[Mnemic].[Health]`;
- whether the problem happens on a new database, and whether `VERIFY DATABASE` and a restore drill succeed.

Never send credentials, connection strings that hold secrets, certificates with private keys, database files, backups, WAL archives or customer data. Report a vulnerability to the security address instead ([reporting a vulnerability](security.md#reporting-a-vulnerability)). During an incident, follow the [incident sequence](operations.md#incident-sequence) first.
