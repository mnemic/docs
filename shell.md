# The shell

Run MQL statements by hand or from a script with `mnemic-shell`, the shell the server's image holds, and read each answer in your terminal.

## Before you start

- You need a server in the container `mnemic`, as the [quickstart](quickstart.md#server-container) starts it. The image puts `mnemic-shell` on its `PATH`, so the shell runs inside the container with `docker exec`.
- Inside the container the shell signs in as `sa`, the server's administrator, with the password the container was started with. To sign in as another user, give it a URL ([connect by URL](#connect-by-url)).
- `sa` may run every statement on this page. Another user needs these roles ([users and roles](MqlReference/auth-admin.md)):
  - To back up a database: `Admin` or `Owner` on it, which give the `DDL` permission `BACKUP` needs.
  - To create a user and grant it a role: `Owner` on the server, which gives `UserAdmin` on every database.
  - To restore a database, to back up or restore the server's identity, and to rotate the certificate: no role gives these, so only `sa` may.
- The example of [a statement over several lines](#write-a-statement-over-several-lines) reads the [sample database](MqlReference/sample-database.md) `shop`, which each client guide creates. Every other example needs only the server.
- A server that asks clients for a certificate admits the shell in its container under every setting of mutual TLS ([details](#details)). A shell on another computer, in a container of its own, presents one of yours ([present a client certificate](#present-a-client-certificate)).
- The commands are written for bash. In PowerShell, write each command on one line. Where a command needs more than that, its PowerShell form follows it.

If no server runs yet, start the quickstart's:

```bash
docker run -d \
  --name mnemic \
  -p 127.0.0.1:5150:5150 \
  -p 127.0.0.1:5152:5152 \
  -v mnemic-data:/data \
  -e MNEMIC_ROOT_PASSWORD=change-this-local-password \
  ghcr.io/mnemic/mnemic:1
```

The server takes a few seconds to start. Until it listens, the shell answers `Could not connect: No server answered at http://127.0.0.1:5151/tls`, so run the command again a moment later.

## Start the shell

1. Open a session on the database `shop`:

   ```bash no-run
   docker exec -it mnemic mnemic-shell \
     -d shop
   ```

   The shell greets you and shows its prompt, which names the database:

   ```text
   mnemic-shell 1.0.0, connected to database shop (Mnemic 1.0.0). Type \help for help.
   shop=>
   ```

   Connecting as `sa` to a database the server does not hold creates it, so the first session on `shop` creates the database. Without `-d` the session is server-level, bound to no database, and the prompt is `(server)=>`.

2. Type `\q`, or press Ctrl-D, to end the session.

3. Check it worked. A command after `-c` runs without a terminal and ends the shell:

   ```bash
   docker exec mnemic mnemic-shell -c "\c"
   ```

   It prints:

   ```text
   The session is server-level: it is bound to no database.
   ```

### Details

With no URL, the shell connects to the server in its own container:

- It asks the server's diagnostics listener for the client port and the certificate's fingerprint, at `MNEMIC_DIAGNOSTICS_ADDRESS` and `MNEMIC_DIAGNOSTICS_PORT`, or `127.0.0.1` and `5151` ([health and metrics](operations.md#health-and-metrics)).
- It connects over TLS and checks the server's certificate by that fingerprint. A server with TLS off is refused, so give such a server a URL.
- Under `MNEMIC_TLS_CLIENT_CERTIFICATES=require`, where every client presents a certificate, the listener also names a file that holds a certificate the server issued at its start for clients on its own host. The shell presents it. Only the server's user can read the file, and `docker exec` runs as that user ([mutual TLS](security.md#mutual-tls)).
- It signs in as `sa` with the password that `MNEMIC_ROOT_PASSWORD` holds, or the file `MNEMIC_ROOT_PASSWORD_FILE` names, the variables the server read it from.
- Once `ALTER USER [sa]` has changed that password, the shell asks for the current one on a terminal. Without a terminal it exits with code `3` ([exit codes](#exit-codes)).

## Connect by URL

Give the shell a connection URL to sign in as another user, or to reach a server other than the container's own. It reads the URL as every client does ([connection URLs](Clients/conventions.md#connection-urls)).

1. Give the URL as the shell's one argument. Inside the container `localhost` is the server itself, and a URL without a port names port `5150`. Put the certificate's fingerprint from the server's log in place of the placeholder ([certificate fingerprints](security.md#certificate-fingerprints)):

   ```bash no-run
   docker exec -it mnemic mnemic-shell "tcps://app@localhost/shop?fingerprint=<fingerprint>"
   ```

2. The URL holds no password, so the shell asks for it and shows nothing while you type:

   ```text
   Password:
   ```

   A URL can hold the password, as `tcps://app:<password>@localhost/shop`, but your terminal's history then keeps it.

To use the `MNEMIC_URL` your terminal holds, such as the quickstart's, pass the variable into the container. Its port must be `5150`, the server's port inside the container:

```bash no-run
docker exec -it \
  -e MNEMIC_URL mnemic mnemic-shell
```

On a computer that runs no server, run the image's shell in a container of its own. `docker run --entrypoint mnemic-shell` starts the shell instead of the server, and `docker run --rm` removes the container when the session ends. Inside that container `localhost` is the container itself, so the URL names the server's host:

```bash no-run
docker run \
  --rm \
  -it \
  --entrypoint mnemic-shell \
  ghcr.io/mnemic/mnemic:1 \
  "tcps://app@db.example.com/shop?fingerprint=<fingerprint>"
```

`-d` binds the session to another database than the URL's, or, with no URL, to a database at all:

```bash
docker exec mnemic mnemic-shell -d shop \
  -c "\c"
```

It prints:

```text
The session is bound to database shop.
```

### Details

- The shell takes the URL from its argument, then from `MNEMIC_URL`, and connects to the server in its container only when neither is given.
- A URL that names no user is refused before anything is sent, with code `2`.
- Without a terminal, a URL without a password ends the shell with code `3` and `The URL holds no password, and there is no terminal to ask for one.`

### Present a client certificate

A server that requires client certificates asks every client for one in the TLS handshake ([mutual TLS](security.md#mutual-tls)). Give the shell the certificate your operator issued you, and its key:

1. Keep the certificate and its key in the folder you run the shell from, such as `app.pem` and `app.key` from step 1 of [mutual TLS](security.md#mutual-tls).

2. Run the image's shell in a container of its own, with that folder mounted at `/certs`, and give both files beside the URL. `docker run --user` runs the shell as you, so it reads a key that only you can read:

   ```bash no-run
   docker run \
     --rm \
     -it \
     --user "$(id -u):$(id -g)" \
     -v "$PWD:/certs:ro" \
     --entrypoint mnemic-shell \
     ghcr.io/mnemic/mnemic:1 \
     "tcps://app@db.example.com/shop?fingerprint=<fingerprint>" \
     --certificate /certs/app.pem \
     --key /certs/app.key
   ```

`--certificate` takes a PEM file or a PKCS #12 archive, such as a `.p12` or `.pfx` file. A PEM file may hold the key as well, and an archive always does, so `--key` is left out for either. The shell asks on the terminal for the password of an encrypted key or archive. Without a terminal it refuses an encrypted one, so a script uses a key that is not encrypted and that only you can read.

A certificate the shell cannot present, such as a file without the certificate's key, ends the shell with code `2` before it connects. Without a certificate, the server refuses the shell in the handshake, and the shell says that the connection ended after the TLS handshake, or on macOS in it ([troubleshooting](troubleshooting.md#the-connection-ends-after-the-tls-handshake)).

## Run a statement

1. In a session, type a statement and end it with `;`. Enter runs it once it is whole:

   ```text
   shop=> LIST DATABASE;
    Name
   ------
    shop
   (1 row)
   shop=>
   ```

2. To run a statement without a session, give it after `-c`:

   ```bash
   docker exec mnemic mnemic-shell -c "LIST DATABASE"
   ```

   It prints:

   ```text
    Name
   ...
    shop
   ...
   ```

   It lists every database you may read, `shop` among them, and then how many there are.

A write prints how many rows it changed, such as `1 row affected`, and other statements print the server's message or `OK`. A statement the server refuses prints `ERROR`, its code, its class and its message, and the session goes on. A collection that does not exist, for example, fails with [`COLLECTION_NOT_FOUND`](MqlReference/errors.md#collection_not_found) and prints `ERROR COLLECTION_NOT_FOUND (User): Collection '[Shop].[Missing]' not found.` The [errors reference](MqlReference/errors.md) explains each code.

## Edit statements on the terminal

A session on a terminal edits the whole statement you are typing, over as many lines as it takes. Any terminal that takes ANSI cursor movement works, including the Windows console, and the shell never asks the terminal where its cursor is.

### Write a statement over several lines

Enter starts a new line until a `;` ends the statement, outside strings, names, comments and brackets. The prompt then ends in `->` rather than `=>`:

```text
shop=> FROM [Mnemic].[Collections]
shop-> WHERE [Name] = '[Shop].[Products]'
shop-> SELECT [Name], [DocumentCount];
 Name              | DocumentCount
-------------------+---------------
 [Shop].[Products] |             4
(1 row)
```

The prompt shows `*` while the session holds a transaction or a migration, as `shop=*>`, so the next statement runs inside it.

### Recall a statement from the history

Up and Down recall the statements you ran. The shell keeps the newest 1,000 in its history file, `shell_history`:

| System | Folder |
|---|---|
| Linux, such as inside the container | `$XDG_STATE_HOME/mnemic`, or `~/.local/state/mnemic` |
| Windows | `%LOCALAPPDATA%\Mnemic` |
| macOS | `~/Library/Application Support/Mnemic` |

The history keeps every password a statement writes masked as `'***'`, so `CREATE USER [app] WITH PASSWORD 'change-this-app-password'` comes back as `CREATE USER [app] WITH PASSWORD '***'`. The shell refuses a statement that gives `'***'` as a password before it sends it, so write the password again before you run a recalled one.

On Linux and macOS only you can read the file. Where the folder cannot be written, as in a container with a read-only root filesystem, the shell keeps the history in memory and says so once.

### Complete a word

Tab completes the word before the cursor with what the server would accept there, such as a keyword, a collection or a field. The shell asks the server on a second session of its own, so a completion never waits behind a running statement.

### Cancel or end

- Ctrl-C while a statement runs cancels it. The statement fails with [`CANCELLED`](MqlReference/errors.md#cancelled), which prints `ERROR CANCELLED (Cancellation)`, and the session goes on.
- Ctrl-C while you type drops the text typed.
- Ctrl-D or `\q` ends the session.

## Create a user

Create a user for each application, with only the roles it needs ([users and roles](MqlReference/auth-admin.md)).

1. In a session as `sa`, create the user and grant it a role on `shop`. Typed in a session, the password stays out of your terminal's history, and the shell's history keeps it masked:

   ```text
   (server)=> CREATE USER [app] WITH PASSWORD 'change-this-app-password';
   1 row affected
   (server)=> GRANT [Writer] TO [app] ON DATABASE shop;
   1 row affected
   ```

2. To script it instead, give each statement after `-c`:

   ```bash
   docker exec mnemic mnemic-shell \
     -c "CREATE USER [app] WITH PASSWORD 'change-this-app-password'" \
     -c "GRANT [Writer] TO [app] ON DATABASE shop"
   ```

   It prints:

   ```text
   1 row affected
   1 row affected
   ```

> [!WARNING]
> A password after `-c` stays in your terminal's history, and the computer's process list shows it while the shell runs. Type real passwords in a session instead.

3. Check it worked:

   ```bash
   docker exec mnemic mnemic-shell -c "LIST GRANTS [app]"
   ```

   It prints:

   ```text
    Username | RoleName | DatabaseName | GrantedAt
   ----------+----------+--------------+----------------------------
    app      | Writer   | shop         | <instant>
   (1 row)
   ```

A second `CREATE USER [app]` fails with [`DUPLICATE_NAME`](MqlReference/errors.md#duplicate_name). To change the password, run `ALTER USER [app] WITH PASSWORD '…'`.

## Run a script

Run statements without a terminal from `-c`, from a script file or from standard input. The shell runs them in order and stops at the first one that fails.

- `-c` runs a statement, several statements separated by `;`, or a meta-command. Give it more than once to run several in order.
- `-f FILE` runs the statements in a file the shell can read, a file of the container's under `docker exec`, and `-f -` reads them from standard input.
- With neither, the shell reads standard input as a script when it is no terminal.

1. Save this script as `report.mql`. Its meta-command, `\x`, shows each row as a record, and its statement lists the grants of `app`, the user from [Create a user](#create-a-user):

   ```text title="report.mql"
   \x
   LIST GRANTS [app];
   ```

2. Pass it to the shell on standard input. `docker exec -i` hands your standard input to the shell:

   ```bash
   docker exec -i mnemic mnemic-shell < report.mql
   ```

   ```powershell
   Get-Content report.mql | docker exec -i mnemic mnemic-shell
   ```

   It prints:

   ```text
   Expanded display is on.
   -[ RECORD 1 ]----------------------------
   Username     | app
   RoleName     | Writer
   DatabaseName | shop
   GrantedAt    | <instant>
   ```

A meta-command in a script stands on a line of its own. A statement ends at its `;`, and the script's last statement may end without one.

## Back up a database

1. Back up `shop` to the container's backups folder. `BACKUP` copies the database while it goes on serving, and `--format expanded` prints its answer as a record:

   ```bash
   docker exec mnemic mnemic-shell \
     -d shop \
     --format expanded \
     -c "BACKUP TO '/backups/shop.mnemic'"
   ```

   It prints:

   ```text
   ...
   Destination                  | /backups/shop.mnemic
   SnapshotCommitSequenceNumber | <n>
   IsPointInTimeRecoveryCapable | false
   ```

   The answer names the backup's file and the commit the backup holds the database as of.

2. Copy the backup and its manifest, `shop.mnemic.manifest.json`, off the server's host. The quickstart's container keeps `/backups` in a volume that `docker rm --volumes` deletes ([back up and restore](backup-restore.md)).

A server with an archive key, `MNEMIC_ARCHIVE_KEY_FILE`, seals every backup it writes under that key. A backup to a folder that does not exist fails with [`BACKUP_DIRECTORY_NOT_FOUND`](MqlReference/errors.md#backup_directory_not_found), and one to a folder the server's user cannot write with [`BACKUP_DIRECTORY_UNWRITABLE`](MqlReference/errors.md#backup_directory_unwritable).

## Back up the server's identity

The server's identity is its users, roles, grants, TLS key and the catalog of its databases. Back it up beside the databases, so that a server whose volumes are lost comes back with them:

```bash
docker exec mnemic mnemic-shell \
  --format expanded \
  -c "BACKUP SERVER TO '/backups/server.mnemic'"
```

It prints:

```text
...
Destination                  | /backups/server.mnemic
SnapshotCommitSequenceNumber | <n>
IsPointInTimeRecoveryCapable | false
```

The file holds the TLS private key and the password hashes. A server with an archive key seals it under that key. A server without one writes it unsealed and logs a warning that names `MNEMIC_ARCHIVE_KEY_FILE` ([server identity](MqlReference/maintenance.md#backup-server)).

## Restore a database

> [!CAUTION]
> A restore replaces the database's data with the backup's, and the reopen ends every session connected to it. Writes made after the backup are lost.

1. Stage the backup for `shop`. The server checks it against its manifest, and the database goes on serving as it is:

   ```bash
   docker exec mnemic mnemic-shell -c "RESTORE DATABASE [shop] FROM '/backups/shop.mnemic' VERIFY"
   ```

   It prints:

   ```text
   Backup verified (<n> pages, <n> bytes) and staged for restore of database 'shop'. REOPEN DATABASE [shop] applies it.
   ```

2. Reopen the database, which puts the staged backup in place:

   ```bash
   docker exec mnemic mnemic-shell -c "REOPEN DATABASE [shop]"
   ```

   It prints:

   ```text
    TerminatedSessions | RestorePromoted
   --------------------+-----------------
                     <n> | true
   (1 row)
   ```

   The answer counts the sessions the reopen ended, and says that it put the restore in place.

Both statements name the database, so they need no `-d`. [Back up and restore](backup-restore.md) covers a restore to a point in time and a server whose volumes are lost.

## Restore the server's identity

> [!CAUTION]
> At the next start the backed-up users, roles, grants, TLS key and database catalog replace the server's current ones.

1. Stage the identity backup:

   ```bash
   docker exec mnemic mnemic-shell -c "RESTORE SERVER FROM '/backups/server.mnemic' VERIFY"
   ```

   It prints:

   ```text
   Server identity backup verified (<n> pages, <n> bytes) and staged for restore. It takes effect when the server restarts: the backed-up users, roles, grants, TLS key and database catalog then replace the current ones, and sa signs in with the password the server starts with.
   ```

2. Restart the server:

   ```bash
   docker restart mnemic
   ```

   The server takes a few seconds to start again, so when the check below answers `Could not connect`, run it again a moment later ([before you start](#before-you-start)).

3. Check it worked. The users and grants are the backup's:

   ```bash
   docker exec mnemic mnemic-shell -c "LIST GRANTS [app]"
   ```

   It prints:

   ```text
    Username | RoleName | DatabaseName | GrantedAt
   ----------+----------+--------------+----------------------------
    app      | Writer   | shop         | <instant>
   (1 row)
   ```

The server presents the backed-up certificate again, so clients keep the fingerprint they trusted when the backup was taken. A backup sealed under an archive key the server's key file lacks fails with [`WAL_ARCHIVE_KEY_MISSING`](MqlReference/errors.md#wal_archive_key_missing). A sealed backup on a server without an archive key fails with [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](MqlReference/errors.md#wal_archive_protection_unsupported).

## Rotate the certificate's key

Rotate the key of the certificate the server made for itself when the key may have leaked. Every client that trusts the server by its fingerprint then needs the new one.

1. Rotate the key:

   ```bash
   docker exec mnemic mnemic-shell \
     --format expanded \
     -c "ALTER SERVER ROTATE CERTIFICATE"
   ```

   It answers with one record. `PreviousFingerprint` holds the fingerprint of the old key, and `Fingerprint` that of the new one, which the server presents to every new connection from now on.

2. Put the new fingerprint in each client's URL, such as after `?fingerprint=` in `MNEMIC_URL`. The shell in the container reads the new one by itself, and so does the Studio the server serves ([Studio](studio.md#rotate-the-certificates-key)).

A server that presents a certificate of its operator's, with `MNEMIC_TLS=file`, refuses the statement with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](MqlReference/errors.md#object_not_in_prerequisite_state). Its message says how to replace that certificate ([certificate fingerprints](security.md#certificate-fingerprints)).

## Options

`mnemic-shell [URL] [options]`

| Option | What it does |
|---|---|
| `-d`, `--database DATABASE` | Bind the session to `DATABASE` instead of the URL's database. |
| `-c`, `--command STATEMENT` | Run `STATEMENT`, several statements or a meta-command, then exit. Give it more than once to run several in order. |
| `-f`, `--file FILE` | Run the statements in `FILE`, or in standard input for `-`, then exit. Give it more than once to run several in order. |
| `--format FORMAT` | Write rows as `table`, `expanded`, `json`, `ndjson` or `csv` ([output formats](#output-formats)). The default is `table`. |
| `--certificate FILE` | Present the client certificate in `FILE`, PEM or PKCS #12, to a server that asks for one ([present a client certificate](#present-a-client-certificate)). |
| `--key FILE` | Read the certificate's private key from the PEM file `FILE`, where the certificate's own file lacks it. |
| `-h`, `--help` | Print the options, the meta-commands and the exit codes, and exit. |
| `--version` | Print the shell's version and exit. |

`-c` and `-f` run in the order given. A long option's value may also follow an `=`, as in `--format=json`.

## Meta-commands

A line that starts with `\` where no statement is pending is a command of the shell's own. It runs only MQL that any client can send, or changes only the shell, and it ends at the end of its line.

| Command | What it does |
|---|---|
| `\c [DATABASE \| -]` | Binds the session to `DATABASE`, or with `-` to none. Alone, it names the database the session is bound to. |
| `\l` | Lists the databases you may read, as `LIST DATABASE` does. |
| `\d [COLLECTION]` | Lists the database's collections, or describes the fields of a collection, such as `\d [Shop].[Orders]`, as `DESCRIBE COLLECTION` does. |
| `\x [on\|off]` | Shows rows as a record each, or as a table again. |
| `\timing [on\|off]` | Shows how long each statement took. |
| `\help`, `\?` | Lists the meta-commands and the keys a session takes. |
| `\q` | Ends the session, as Ctrl-D does. |

## Output formats

`--format` chooses how the shell writes rows, and `\x` switches a session between `table` and `expanded`:

| Format | What it writes |
|---|---|
| `table` | Aligned columns with numbers to the right, then the number of rows. A nested value shows as the MQL literal that writes it, such as `['wireless', 'usb-c']`, and NULL as `NULL`. |
| `expanded` | One record per row and a line per column, for rows too wide for a table. |
| `json` | One JSON array of the rows' objects per statement, each value by its type. |
| `ndjson` | One JSON object per row, a line each. |
| `csv` | RFC 4180 records: a heading per statement, then a record per row, each ended by CR LF. NULL is an empty value. |

### Details

- `table`, `expanded` and `csv` show an instant on the clock of the shell's time zone, to the second. Set `TZ`, as with `docker exec -e TZ=Europe/Stockholm`, to read another zone. `json` and `ndjson` keep the offset the value was stored with and every digit of its fraction.
- Rows go to standard output and failures to standard error. With `json`, `ndjson` and `csv`, the shell's own messages, such as `1 row affected`, go to standard error too, so standard output holds rows alone.
- Every line the shell writes ends with LF, on every system. A `csv` record ends with CR LF instead, as RFC 4180 specifies, whether standard output is a terminal, a file or a pipe. A line break inside a quoted value stays as the value holds it.
- A row's `Meta` fields are not written. Select one under a name of your own to see it ([Meta fields](MqlReference/system-collections.md#meta-fields)).
- Columns line up by the columns each character takes on the terminal: an East Asian wide character or an emoji takes two.
- Control characters in a value or a server's message show as symbols, so data cannot drive your terminal.

## Exit codes

A script reads how the shell ended from its exit code:

| Code | When |
|---|---|
| `0` | Every statement ran, or a session ended on `\q` or Ctrl-D, whatever failed in it. |
| `1` | The shell could not write its output, as when the disk is full, or failed in a way it did not foresee, which it reports after `mnemic-shell:` on standard error. |
| `2` | The command line or the configuration was refused. That is an unknown option, a URL that the client refuses or that names no user, a setting that names no listener or password, or a script file that is unreadable or not UTF-8. |
| `3` | No connection could be opened or kept: the server could not be reached, refused the sign-in or ended the session, or no password could be asked for. |
| `4` | A statement failed, was cancelled or could not be split from the script, or a meta-command was unknown or refused its argument. |

`mnemic-shell --help` ends with the same list: `Exit codes: 0 success, 1 output that cannot be written or an unforeseen failure, 2 usage or configuration, 3 connection or authentication, 4 statement failure.`

A server plugin can end a session, as one does before maintenance of its server ([sessions a server plugin ends](Protocol/connection.md#sessions-a-server-plugin-ends)). None of the statements the end refused ran, so the shell runs its next statement on a new session and goes on, sending it again when the end refused it. The shell exits with code `3` only when the ended session held what a new session would not have, such as a setting changed with `SET` or a subscription, and says that the server ended the session.

A script stops at its first failure and exits with its code:

```bash
docker exec mnemic mnemic-shell -d shop \
  -c "FROM [Shop].[Missing]" || echo "exit code $?"
```

```powershell
docker exec mnemic mnemic-shell -d shop \
  -c "FROM [Shop].[Missing]"
if($LASTEXITCODE -ne 0) { "exit code $LASTEXITCODE" }
```

It prints:

```text
exit code 4
```

The statement fails with [`COLLECTION_NOT_FOUND`](MqlReference/errors.md#collection_not_found), and the shell's `ERROR COLLECTION_NOT_FOUND (User)` line goes to standard error.

Once `ALTER USER [sa]` has changed `sa`'s password, the password the container was started with fails to sign in. A shell without a URL then asks for the current password on a terminal. Without a terminal it exits with code `3`, and says:

```text
Could not connect: sa's password is no longer MNEMIC_ROOT_PASSWORD; pass a URL or run interactively.
```

Give the current password in a URL, or run the shell on a terminal, which asks for it.

If the shell cannot connect, see [TLS connection fails](troubleshooting.md#tls-connection-fails) and [authentication fails](troubleshooting.md#authentication-fails).

## See also

- [Studio](studio.md) — run the same statements in a window.
- [Back up and restore](backup-restore.md) — backups, restores and recovery to a point in time.
- [Users and roles](MqlReference/auth-admin.md) — `CREATE USER`, `GRANT` and the built-in roles.
- [Maintenance](MqlReference/maintenance.md) — `BACKUP`, `RESTORE` and the server's identity.
- [Security](security.md) — certificate fingerprints and mutual TLS.
