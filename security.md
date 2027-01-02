# Security

Protect a Mnemic server's credentials, connections and data: its certificate, the network it listens on, client certificates, audit, and encryption at rest.

## At a glance

| Area | What the server does by default | What to do |
|---|---|---|
| Credentials | Requires a password for `sa`, with no default | Give it in a [secret file](#secrets-in-files). |
| Transport | Serves TLS with a self-signed certificate, which clients trust by its [fingerprint](#certificate-fingerprints) | In production, serve a [certificate of your own](installation.md#use-a-certificate-of-your-own). |
| Network | Listens on every interface inside its container | Publish its ports on `127.0.0.1` unless remote clients need them ([network exposure](#network-exposure)). |
| Client certificates | Asks for none | Turn on [mutual TLS](#mutual-tls) for clients on other hosts. |
| Audit | Keeps no trail | Keep one of refused statements, or of every statement ([audit](#audit)). |
| Data at rest | Writes plaintext databases | Give a storage key at the data volume's first start ([data at rest](#data-at-rest)). |
| Backups | Writes unsealed backups | Give an archive key, which seals every backup ([the archive key](#the-archive-key)). |

## Deployment model

Mnemic is a single-node database for trusted deployments. The server provides mandatory authentication, role-based authorization, TLS, bounded unauthenticated work, audit facilities, and fail-closed integrity checks. It is not an isolation boundary for hostile tenants sharing one server process. Plugins run in-process and are fully trusted code.

## Credentials

The `sa` bootstrap password has no compiled default. The standalone host requires exactly one of `MNEMIC_ROOT_PASSWORD` or `MNEMIC_ROOT_PASSWORD_FILE`. Prefer a mounted secret file ([secrets in files](#secrets-in-files)), restrict its permissions, rotate credentials through MQL, and avoid credentials in command histories, process arguments, or URLs.

The server remembers the configured root password it last applied. A password set with `ALTER USER [sa] WITH PASSWORD` survives restarts while the configured password stays the same. Changing the configured password and restarting resets `sa` to it, the way back in when the rotated password is lost ([ALTER USER](MqlReference/auth-admin.md#alter-user)).

Authentication is always enabled. The server limits failed sign-ins per source address and per source address and user name, and bounds the password hashing it runs at once across the process. Only a failed verification counts against a limit, so correct credentials are never refused for how many arrive at once ([users and grants](MqlReference/auth-admin.md#roles-and-per-database-authorization)). Authentication records must use the exact current v1 shape. A successful login may raise an outdated password work factor, which is security maintenance inside that shape, not a change of format.

A change of users, roles or grants whose outcome only a restart's recovery can tell fails closed: until the server restarts, it refuses every sign-in, and every statement of a session but `sa`'s, with [`AUTHORIZATION_STATE_UNKNOWN`](MqlReference/errors.md#authorization_state_unknown). A statement a server plugin adds that needs no permission still runs.

### Remembered password checks

A full password check takes about a sixth of a second of one core, on purpose. When a server comes back after a restart, every connection of every client signs in at once, mostly with the same few passwords. So the server remembers for 10 minutes that a user's password passed the full check, and accepts the user's next sign-ins with it at a sixtieth of the cost.

- **What stays the same.** A wrong password gets the full check every time and counts against the limits on failed sign-ins. A changed password, a disabled user or a dropped one ends what is remembered at once, also for a sign-in that is running.
- **What is kept.** Of the password it remembers only a value derived from it with a key of the process. Both exist in memory alone, for at most 1,024 users, and appear in no log, view or metric. The time counts from the full check and is not extended by later sign-ins.
- **What it costs.** Whoever can read the whole memory of the server's process can test guesses at the passwords of the users who signed in during those 10 minutes, at a sixtieth of the cost of a guess at the stored hash. A weak password falls sooner that way. A long random one does not. The same reader finds a few passwords in clear, whether checks are remembered or not ([passwords in memory](#passwords-in-memory)).
- **What outlives it.** A core dump, a hibernation image and a page in the operating system's swap keep what the memory held. Run the server without core dumps (`ulimit -c 0`, or `LimitCORE=0` in a systemd unit), and on a machine whose swap is encrypted or off. Let nobody but the server's own operating system user and the machine's administrators read its memory. The container image already refuses dumps by the .NET diagnostics tools.

Set `MNEMIC_REMEMBER_PASSWORD_CHECKS` to a shorter [duration](configuration.md#durations), or to `off` to give every sign-in the full check. The server reads it at start, so a change takes a restart, which ends everything remembered. The server log says at each start whether checks are remembered: `A password that passed its check is remembered for 00:10:00.` or `No password check is remembered: every sign-in gets the full check.`

### Passwords in memory

The server clears its copies of a client's password as soon as the sign-in is answered. These stay readable for whoever can read the memory of the server's process:

- The passwords of the sign-ins under way.
- `sa`'s configured password, for as long as the server runs.
- A password that `CREATE USER` or `ALTER USER` set, until the memory the statement lay in is used again, or the server restarts.
- Now and then a password in the memory of the operating system's TLS library, which the server cannot clear, until that memory is used again.

So let nobody but the server's own operating system user and the machine's administrators read its memory, and keep core dumps off and swap encrypted, as above.

## Secrets in files

Give the server each secret in a file, such as a mounted Docker or Kubernetes secret, so no password shows in its environment, in `docker inspect` or in a compose file. The how-tos on this page give the server `sa`'s password this way. Write it into `mnemic-root-password.txt`, readable by the container's user, UID `1654`, unless the folder holds one already:

```sh
[ -e mnemic-root-password.txt ] ||
  head -c 24 /dev/urandom | base64 | tr '+/' '-_' > mnemic-root-password.txt
sudo chown root:1654 mnemic-root-password.txt
sudo chmod 0440 mnemic-root-password.txt
```

A compose file names the file under `secrets`, and the variable names where Compose mounts it, `/run/secrets/<name>`, as in [installation](installation.md#run-the-server).

| Secret | Variable | File variable |
|---|---|---|
| Root password, required | `MNEMIC_ROOT_PASSWORD` | `MNEMIC_ROOT_PASSWORD_FILE` |
| PFX password, optional | `MNEMIC_TLS_CERT_PASSWORD` | `MNEMIC_TLS_CERT_PASSWORD_FILE` |
| Audit anchor key, required for audit | none | `MNEMIC_AUDIT_ANCHOR_KEY_FILE` |

The storage and archive keys are files too, in the key-file format ([key files](configuration.md#key-files)).

- Set exactly one variable of the root password and at most one of the PFX password. Setting both of one secret fails startup with exit code `2` in every TLS mode, with `Invalid server configuration: Configure at most one of MNEMIC_TLS_CERT_PASSWORD or MNEMIC_TLS_CERT_PASSWORD_FILE.` or the root password's `Configure exactly one of ...`.
- The server reads a secret file as UTF-8 text and removes its terminal CR and LF characters, so the line ending an editor or `echo` writes is not part of the secret.
- A secret file holds at most 1 MiB, and so does a pipe, which the server reads to its end. A file that changes while the server reads it is refused.
- A file that is missing, cannot be read or is not UTF-8 fails startup with exit code `2` and names its variable. No message quotes what a secret file holds.
- The audit anchor key file holds the key as base64 text, never raw bytes ([audit](#audit)).

<a id="transport-security"></a>

## Certificate fingerprints

A client trusts a server's self-signed certificate by its fingerprint: the SHA-256 of the certificate's public key, the bytes of its SubjectPublicKeyInfo. The fingerprint names the key rather than one certificate, so it stays the same when the server renews the certificate over that key, as an SSH host key does.

TLS mode `auto` is the standalone default. The server creates a self-signed certificate on its first start, with a new ECDSA P-256 key, and keeps it in its master database. At every start it logs the fingerprint in a row whose message begins `TLS enabled — certificate fingerprint`, and [installation](installation.md#run-the-server) prints it from the log. Clients take it in their options or in the URL's `?fingerprint=` ([certificate fingerprints](Clients/conventions.md#certificate-fingerprints)). Automatic TLS suits development, and a server that only your own clients reach.

In production, run TLS mode `file` with a certificate a certificate authority issued for the server's host name ([use a certificate of your own](installation.md#use-a-certificate-of-your-own)). A client trusts it through its system's trust store and the host name, with no fingerprint. Clients accept TLS 1.2 and 1.3. Mnemic exposes no SHA-1 certificate hash.

### Renewal keeps the fingerprint, rotation changes it

- **Renewal.** The automatic certificate is valid for 365 days. Within 30 days of its expiry the server renews it over the same key, at a start or at a check every six hours, so the fingerprint stays. It logs `Renewed server certificate (fingerprint <fingerprint> kept, expires <instant>)`.
- **Rotation.** `ALTER SERVER ROTATE CERTIFICATE`, which `sa` runs on any connection, makes a new key and answers both fingerprints ([server identity](MqlReference/maintenance.md#alter-server-rotate-certificate)). The server logs `Rotated the server certificate to a new key: fingerprint <old> is replaced by <new>.` Distribute the new fingerprint to clients out of band.
- **A certificate of your own.** The server never renews it. A certificate outside its validity period, expired or valid only from a later time, stops the server's start with exit code `2` and a line that begins `Invalid server configuration: MNEMIC_TLS_CERT_FILE names`, which gives the period it is valid in. A new file has the fingerprint of its own key, which a client that trusts the certificate by name never needs.
- **A restore of the server's identity** brings back the backed-up key, and with it the backed-up fingerprint ([back up the server's identity](backup-restore.md#back-up-the-server-identity)).

To watch the certificate, read the diagnostics listener's `/tls`, which answers the fingerprint and `notAfter`, the certificate's expiry, and its `/metrics`, whose `mnemic_tls_cert_expiry_seconds` counts the seconds until that expiry and `mnemic_tls_cert_swaps_total` counts renewals and rotations ([health and metrics](operations.md#health-and-metrics)). Alert on the `Rotated the server certificate` line, which means clients need the new fingerprint, and on an expiry within 30 days for a certificate of your own.

### Development controls

Plain TCP transmits credentials in cleartext. It requires `MNEMIC_TLS=off` plus `MNEMIC_ACCEPT_PLAINTEXT_CREDENTIALS=true`. A listener beyond loopback additionally requires `MNEMIC_UNSAFE_ALLOW_REMOTE_PLAINTEXT=true`. Treat these as isolated development controls.

A client trusts a server's own certificate by its fingerprint. Only the .NET client can instead accept any server certificate, through `ClientTlsOptions.AcceptAnyServerCertificate`, which must remain confined to development as plain TCP does. The TypeScript, Python, Go, Java, Rust and PHP clients have no such option. Two of them also refuse a TLS configuration of the application's own that skips verifying the server:

- the Python client an `ssl.SSLContext` whose `verify_mode` is `CERT_NONE`;
- the Go client a `tls.Config` with `InsecureSkipVerify` set, unless a fingerprint or the configuration's own `VerifyConnection` or `VerifyPeerCertificate` verifies the server instead.

## Network exposure

The server listens on `127.0.0.1` unless `--listen-address` names another address. The image starts it with `--listen-address 0.0.0.0`, so inside its container the server listens on every interface, and what Docker publishes decides who reaches it. The compose file in [installation](installation.md#run-the-server) publishes the database port `5150` and Studio's port `5152` on `127.0.0.1` alone, so only the Docker host reaches them.

> [!WARNING]
> Docker opens a published port through firewall rules of its own, ahead of the host's, so a port published on every address, such as `"5150:5150"`, is reachable from other hosts even where ufw or firewalld would refuse it. Publish on `127.0.0.1` unless clients on other hosts need the server, and then admit only them, in Docker's `DOCKER-USER` chain or a firewall in front of the host.

- **Studio**, on port `5152`, serves HTTPS with the server's own certificate, and its sign-in carries database credentials, so publish it as you publish `5150` ([Studio](studio.md)). Without TLS it serves plain HTTP on loopback alone.
- **The diagnostics listener**, port `5151`, binds loopback unless `MNEMIC_DIAGNOSTICS_ADDRESS` names another address. It has no TLS or authentication, omits sensitive labels and serves no database content, so admit only the scraper to it ([health and metrics](operations.md#health-and-metrics)).

## Mutual TLS

Mutual TLS makes a client prove itself with a certificate before it signs in. These steps run the server image on a Linux Docker host, beside the root password's file from [secrets in files](#secrets-in-files). They make a test certificate authority with `openssl`. In production, use the authority that issues your client certificates instead.

1. On the Docker host, make the authority and a client certificate it issues, and make the authority's certificate readable by the container's user, UID `1654`:

   ```sh
   openssl req -x509 \
     -newkey ec \
     -pkeyopt ec_paramgen_curve:P-256 \
     -nodes \
     -subj "/CN=Example client CA" \
     -addext "basicConstraints=critical,CA:TRUE" \
     -addext "keyUsage=critical,keyCertSign,cRLSign" \
     -days 365 \
     -keyout client-ca.key \
     -out client-authorities.pem
   openssl req -new \
     -newkey ec \
     -pkeyopt ec_paramgen_curve:P-256 \
     -nodes \
     -subj "/CN=app" \
     -keyout app.key \
     -out app.csr
   cat > app.ext <<'EOF'
   basicConstraints=CA:FALSE
   keyUsage=critical,digitalSignature
   extendedKeyUsage=clientAuth
   EOF
   openssl x509 -req \
     -in app.csr \
     -CA client-authorities.pem \
     -CAkey client-ca.key \
     -CAcreateserial \
     -extfile app.ext \
     -days 30 \
     -out app.pem
   sudo chown root:1654 client-authorities.pem
   sudo chmod 0440 client-authorities.pem
   ```

2. Save this `compose.yaml`, which gives the container the authority's certificate as a secret and names it in `MNEMIC_TLS_CLIENT_CA_FILE`. To keep the settings of another how-to, keep its lines in the file too:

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
         - MNEMIC_TLS_CLIENT_CA_FILE=/run/secrets/client_authorities
       secrets:
         - mnemic_root_password
         - client_authorities
       restart: unless-stopped
       stop_grace_period: 30s
       mem_limit: 8g

   secrets:
     mnemic_root_password:
       file: ./mnemic-root-password.txt
     client_authorities:
       file: ./client-authorities.pem

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

3. Start the server:

   ```sh
   docker compose up --wait
   ```

4. Check it worked. A connection through the published port reaches the server from another address than its own, so it must present a certificate. Connect without one, and hold the connection open for a second so the server's answer arrives before `openssl` ends it:

   ```sh
   sleep 1 | openssl s_client \
     -connect localhost:5150 \
     -brief \
     || echo "Refused without a certificate"
   ```

   It prints:

   ```text
   Refused without a certificate
   ```

   TLS 1.3 completes the handshake on the client's side first, so `openssl` reports `CONNECTION ESTABLISHED` on standard error. The server then refuses the handshake and closes the connection, so `openssl` fails with `unexpected eof while reading`. Connect with the client certificate:

   ```sh
   sleep 1 | openssl s_client \
     -connect localhost:5150 \
     -cert app.pem \
     -key app.key \
     -brief \
     && echo "Accepted with app.pem"
   ```

   It prints:

   ```text
   Accepted with app.pem
   ```

   A client then signs in with its user's password, as every client does. Each client guide shows how to present a certificate, such as the [.NET client's](Clients/DotNet/connecting.md#mutual-tls).

The authority file's certificates are the only trust anchors a client certificate's chain may end at. The system's trust store is not used.

- A client on another host without a certificate, or with one that no listed authority issued, is refused in the handshake.
- A client on the server's own host, which reaches it through loopback, may connect without a certificate and sign in with its password alone, under the default `MNEMIC_TLS_CLIENT_CERTIFICATES=require-remote`. `mnemic-shell` in the server's container connects that way. Set `MNEMIC_TLS_CLIENT_CERTIFICATES=require` to make every client present one, on loopback too.
- Under `require`, the server issues a client certificate at each start for clients on its own host, and writes it with its key to a file that only the server's user can read. The diagnostics listener names that file, so `mnemic-shell` in the container presents the certificate with no setting ([the shell](shell.md#details)). The server admits it only through loopback, so a copy taken to another host opens nothing there.
- The Studio the server serves connects to it with a client certificate the server makes at each start for the clients it hosts, which no file or setting of yours holds. The server admits it in every mode, on loopback and at the one address `--listen-address` names. Studio's listener then asks every browser for a certificate the client authorities issued, loopback ones too, so Studio opens for no one the server would refuse.
- Revocation is checked online by default, for each certificate of the chain that names a CRL distribution point or an OCSP responder. A source that is named but cannot be reached refuses the client. `MNEMIC_TLS_CLIENT_REVOCATION=offline` checks only what the host has cached, and `nocheck` checks nothing.
- A chain whose certificates name neither, as a private authority's often do, is accepted on its trust alone. The server then logs a warning once, which begins `A client certificate was admitted whose chain names no CRL distribution point or OCSP responder`.

> [!WARNING]
> A TCP proxy, an SSH tunnel or a service-mesh sidecar on the server's host forwards remote clients through loopback, so the default lets them connect without a certificate. Where such a forwarder runs beside the server, set `MNEMIC_TLS_CLIENT_CERTIFICATES=require`. The shell in the container still connects, with the certificate the server issued for its own host, and a shell elsewhere presents one of yours with `--certificate` ([present a client certificate](shell.md#present-a-client-certificate)).

Mutual TLS needs `MNEMIC_TLS=auto` or `file`. Beside `MNEMIC_TLS=off` the server exits with code `2` and prints `Invalid server configuration: MNEMIC_TLS_CLIENT_CA_FILE needs TLS, whose handshake asks for a client certificate; it is refused beside MNEMIC_TLS=off.` ([configuration](configuration.md#mutual-tls)).

## Audit

Turn on audit to keep a tamper-evident trail of authorization decisions, which the server checks against an anchor file kept outside its data volume. These steps run the server image on a Linux Docker host, beside the root password's file from [secrets in files](#secrets-in-files).

1. On the Docker host, make the anchor's key, readable by the container's user, UID `1654`, and a directory for the anchor that the user can write:

   ```sh
   [ -e mnemic-audit-key.txt ] ||
     head -c 32 /dev/urandom | base64 > mnemic-audit-key.txt
   sudo chown root:1654 mnemic-audit-key.txt
   sudo chmod 0440 mnemic-audit-key.txt
   mkdir -p audit
   sudo chown 1654:1654 audit
   ```

   A named volume does not work for the anchor: the image has no `/audit` directory, so a new volume mounted there belongs to `root`, and the server refuses to start with exit code `2`:

   ```text
   Invalid server configuration: MNEMIC_AUDIT_ANCHOR_FILE names '/audit/mnemic.anchor', whose directory '/audit' the server cannot create the anchor in; give the server's user write access to it.
   ```

2. Make the binding id, a UUID that names this deployment, and write it into `mnemic-audit.env`, unless the folder holds one already:

   ```sh
   [ -e mnemic-audit.env ] ||
     echo "MNEMIC_AUDIT_BINDING_ID=$(cat /proc/sys/kernel/random/uuid)" > mnemic-audit.env
   ```

   Keep the file for the deployment's lifetime, since a server started with another binding id refuses its anchor.

3. Save this `compose.yaml`, which gives the container the key as a secret, the directory as `/audit`, the audit variables, and the binding id from `mnemic-audit.env`:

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
         - ./audit:/audit
       read_only: true
       tmpfs:
         - /tmp:size=64m,mode=1777
       cap_drop:
         - ALL
       security_opt:
         - no-new-privileges:true
       env_file:
         - mnemic-audit.env
       environment:
         - MNEMIC_TLS=auto
         - MNEMIC_ROOT_PASSWORD_FILE=/run/secrets/mnemic_root_password
         - MNEMIC_AUDIT_MODE=DenialsOnly
         - MNEMIC_AUDIT_ANCHOR_FILE=/audit/mnemic.anchor
         - MNEMIC_AUDIT_ANCHOR_KEY_FILE=/run/secrets/mnemic_audit_key
       secrets:
         - mnemic_root_password
         - mnemic_audit_key
       restart: unless-stopped
       stop_grace_period: 30s
       mem_limit: 8g

   secrets:
     mnemic_root_password:
       file: ./mnemic-root-password.txt
     mnemic_audit_key:
       file: ./mnemic-audit-key.txt

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

4. Start the server:

   ```sh
   docker compose up --wait
   ```

5. Check it worked by making the server refuse a statement. As `sa`, create a user with no grants:

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "CREATE USER [audit_check] WITH PASSWORD 'audit-check-password-1'"
   ```

   It prints:

   ```text
   1 row affected
   ```

   Sign in as `audit_check` and run a statement it may not run. The shell in the container reaches the server by its compose service name, `mnemic`, and trusts it by the fingerprint its log names:

   ```sh
   fingerprint="$(docker compose logs mnemic \
     | grep -o 'certificate fingerprint [0-9A-F]\{64\}' \
     | tail -n 1 \
     | awk '{ print $3 }')"
   docker compose exec mnemic mnemic-shell \
     "tcps://audit_check:audit-check-password-1@mnemic:5150?fingerprint=$fingerprint" \
     -c "LIST USERS" \
     || echo "Refused for audit_check"
   ```

   It prints:

   ```text
   Refused for audit_check
   ```

   The statement fails with [`INSUFFICIENT_PRIVILEGE`](MqlReference/errors.md#insufficient_privilege), which the shell reports on standard error as `ERROR INSUFFICIENT_PRIVILEGE (User): Permission denied.` As `sa`, read the trail ([LIST AUDIT](MqlReference/auth-admin.md#list-audit)) on a server that had refused nothing before, and drop the user:

   ```sh
   docker compose exec mnemic mnemic-shell --format expanded \
     -c "LIST AUDIT"
   docker compose exec mnemic mnemic-shell -c "DROP USER [audit_check]"
   ```

   It prints:

   ```text
   -[ RECORD 1 ]------------------------------
   Timestamp      | <instant>
   Username       | audit_check
   Statement      | LIST USERS
   Decision       | Deny
   Reason         | UserAdmin denied
   TargetDatabase | NULL
   1 row affected
   ```

   The last line is the answer of `DROP USER`.

   `DenialsOnly` keeps no statement the server allowed, so `CREATE USER`, `LIST AUDIT` and `DROP USER` are not in the trail.

| `MNEMIC_AUDIT_MODE` | Decisions kept |
|---|---|
| `off` (default) | None. |
| `DenialsOnly` | Every refused statement. |
| `AllowsAndDenials` | Every statement the server authorized or refused, except a plugin's statement that needs no permission. |

| `MNEMIC_AUDIT_FAILURE_MODE` | When a decision's record cannot be kept |
|---|---|
| `DropWrite` (default) | The statement runs, and `mnemic_auth_audit_events_dropped_total` on `/metrics` counts the lost record ([health and metrics](operations.md#health-and-metrics)). |
| `FailOperation` | The statement is refused, so nothing runs without its record. |
| `Shutdown` | The statement is refused, and every database the server hosts is quarantined with [`AUDIT_FAILSTOP`](MqlReference/errors.md#engine-faults), which only `sa` resumes ([health](MqlReference/health.md#alter-engine-resume)). |

A plugin's statement that needs no permission keeps no record, so no failure mode refuses it for its record ([users and roles](MqlReference/auth-admin.md#roles-and-permissions)). A database that `Shutdown` quarantined refuses it as it refuses other statements.

- A mode other than `off` needs `MNEMIC_AUDIT_ANCHOR_FILE`, `MNEMIC_AUDIT_ANCHOR_KEY_FILE` and `MNEMIC_AUDIT_BINDING_ID`. Without one of them startup fails with exit code `2`, such as `Invalid server configuration: MNEMIC_AUDIT_MODE turns audit on, which needs MNEMIC_AUDIT_ANCHOR_FILE, MNEMIC_AUDIT_ANCHOR_KEY_FILE and MNEMIC_AUDIT_BINDING_ID; MNEMIC_AUDIT_ANCHOR_FILE is not set.`
- The anchor file's path is absolute. Its directory must exist, and the server's user must be able to create the anchor in it. Let that user list the directory too, since the server flushes it to make the new file's name durable. Where it cannot, it starts and logs a `warn` line that begins `The directory of the external audit anchor`. The server creates the file on its first start with audit on, while the trail holds no rows, and appends to it as it records decisions.
- Keep the anchor file in place for the deployment's lifetime. A server whose trail holds rows refuses to start beside an anchor that holds none, such as one deleted, emptied or replaced, with [`AUDIT_ANCHOR_MISSING`](MqlReference/errors.md#audit_anchor_missing), because whoever removed the anchor could have rolled the trail back with it. The message begins `The external audit anchor '/audit/mnemic.anchor' holds no frame`.
- A power loss while the server writes a record can leave that record damaged at the end of the anchor. The next start puts the damaged end aside in a file beside the anchor, such as `/audit/mnemic.anchor.torn-1204`, and goes on from the last whole record. It logs a `warn` line that begins `The last record of the external audit anchor` and records the loss in the trail as a `(server)` row, `AUDIT ANCHOR RECORD LOST`. No decision in the trail is lost with it. Any other damage to the anchor refuses startup.
- The file with the damaged end is evidence, and it can hold parts of decisions, so only the server's own user can read it. Its name ends in `.unrecorded` until the trail has the row. When a start ends before that, the next one adds the row. A `warn` line that begins `Passed over files beside the external audit anchor` counts files with such names that got no row, such as ones the server cannot read. If the power did not go, find out who can write the anchor: somebody may have changed it.
- To start over after losing the anchor, put it back if you can. Otherwise start the server once with `MNEMIC_AUDIT_ANCHOR_REPROVISION=true`, then remove the setting. That start makes a new anchor at the trail's current head, logs it as a `crit` line, and records it in the trail as a `(server)` row, but it cannot detect a rollback made before it.
- A restore of the server's identity rolls the trail back to its backup on purpose. The anchor accepts that rollback, to a head it recorded before, and keeps a restore record of it that names the backup by its path and its manifest's SHA-256 ([RESTORE SERVER](MqlReference/maintenance.md#restore-server--verify)). Every other rollback refuses startup.
- A server plugin may install a snapshot of another server's master database in place of this server's. The trail stays with the server that kept it, so the install empties this server's trail. The next start does not refuse that: the anchor records the trail's rows as pruned, and the start logs it as a `crit` line that begins `Recorded an install from another host in the external audit anchor`. The trail then continues from their last sequence with a `(server)` row, `INSTALL FROM ANOTHER HOST`.
- The key file decodes to at least 32 bytes. A binary file and a shorter key are refused.
- Keep the anchor file and its key apart from the data volume, so whoever can change the data, such as by restoring an older copy of the volume, cannot also change the anchor. Whoever can write both the data volume and the anchor file and can read the key can rewrite the trail undetected.
- Keep the key and the binding id for the deployment's lifetime. A server started with another key or binding id refuses to start against an existing anchor file.
- `MNEMIC_AUDIT_RETENTION`, a [duration](configuration.md#durations) of `2160h` (90 days) by default, sets how old a decision's row gets before an hourly pass deletes it. Retention never shortens the anchor file. Copy it aside by your own evidence policy and keep the file itself in place, since a replaced anchor is refused like a lost one.
- With audit off the server opens no anchor and reads none of its files, but still refuses a malformed binding id or a relative anchor path.

## Data at rest

Storage encryption keeps a copy of the data volume unreadable without its key. The server encrypts and authenticates the master database and every user database with AES-GCM, including their pages, WAL, plugin snapshots and temporary spill. It refuses a page or a WAL record that was altered, moved or replaced. A server plugin that keeps files of its own can protect them under the same key.

A data directory is encrypted from its first start or never: a database is encrypted only when it is created, and a plaintext database is not converted in place. A server given `MNEMIC_STORAGE_KEY_FILE` on a data volume whose databases are not encrypted exits with code `2` and [`ENCRYPTION_DOWNGRADE`](MqlReference/errors.md#encryption_downgrade). [Encrypt the databases and seal the backups](installation.md#encrypt-the-databases-and-seal-the-backups) turns it on with a new installation. These steps turn it on for a server whose databases you can lose, beside the root password's file from [secrets in files](#secrets-in-files):

1. On the Docker host, write the key file, readable by the container's user, UID `1654`:

   ```sh
   [ -e mnemic-storage-key.txt ] ||
     echo "$(cat /proc/sys/kernel/random/uuid) $(head -c 32 /dev/urandom | base64)" \
       > mnemic-storage-key.txt
   sudo chown root:1654 mnemic-storage-key.txt
   sudo chmod 0440 mnemic-storage-key.txt
   ```

   The file holds a key on one line, its id, which is a UUID, a space and the base64 of 32 random bytes ([key files](configuration.md#key-files)).

2. Save this `compose.yaml`, which gives the container the key file as a secret and names it in `MNEMIC_STORAGE_KEY_FILE`:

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
       secrets:
         - mnemic_root_password
         - mnemic_storage_key
       restart: unless-stopped
       stop_grace_period: 30s
       mem_limit: 8g

   secrets:
     mnemic_root_password:
       file: ./mnemic-root-password.txt
     mnemic_storage_key:
       file: ./mnemic-storage-key.txt

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

> [!CAUTION]
> `docker compose down --volumes` deletes the volumes and everything on them, and cannot be undone.

3. Start the server on new volumes. A server already started in this folder holds plaintext databases, which refuse the key, so stop it and delete its volumes, with every database and backup on them:

   ```sh
   docker compose down --volumes
   docker compose up --wait
   ```

4. Check it worked. Connecting as `sa` to `app` creates the database, and `[Mnemic].[Capabilities]` says whether its storage is encrypted:

   ```sh
   docker compose exec mnemic mnemic-shell -d app \
     -c "FROM [Mnemic].[Capabilities] WHERE [Name] = 'Encryption' SELECT [Value]"
   ```

   It prints:

   ```text
    Value
   -------
    true
   (1 row)
   ```

Keep the key file off the data volume, since a copy of the volume beside its key reads as plaintext. Back it up apart from the volume: without its key a database cannot be opened, and neither can a backup of it. A start without the key exits with code `2` and prints `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is not set, and the databases of the data directory '/data' are encrypted (ENCRYPTION_KEY_REQUIRED). Set it to the key file they were encrypted under.`

Encryption at rest covers what the server writes. Encrypt the volume as well where crash dumps or the operating system's swap can hold a database's pages, and test recovery with the real key lifecycle. The same dumps and swap can hold passwords ([remembered password checks](#remembered-password-checks)). Page checksums detect corruption in every database. Without storage encryption they do not conceal what a page holds.

An encrypted database cannot archive its WAL, so a server with `MNEMIC_STORAGE_KEY_FILE` has no [point-in-time recovery](wal-archiving-pitr.md) ([limitations](limitations.md#deployment)).

### Rotate the storage key

1. Back up the server identity and every database ([back up the server identity](backup-restore.md#back-up-the-server-identity)). The change writes every page of every database again. An interruption loses nothing, but a disk that fails under that load can.

   A backup reads every page, so it also fails at a damaged one, and the key of a database with a damaged page does not change. [See to the page](troubleshooting.md#verify-database-reports-corruption) first.

2. Add a new key as the first line of the key file, and keep the current key below it:

   ```sh
   echo "$(cat /proc/sys/kernel/random/uuid) $(head -c 32 /dev/urandom | base64)" \
     > mnemic-storage-key.txt.new
   sudo cat mnemic-storage-key.txt >> mnemic-storage-key.txt.new
   sudo chown root:1654 mnemic-storage-key.txt.new
   sudo chmod 0440 mnemic-storage-key.txt.new
   sudo mv mnemic-storage-key.txt.new mnemic-storage-key.txt
   ```

3. Start the server again on the new file. A container keeps the secret file it was created with, so recreate it:

   ```sh
   docker compose up --wait \
     --force-recreate mnemic
   ```

   With a storage key, the server opens every database at its start and rewrites each one whose key is not the first line's under it. A start that rotates takes longer than one that rotates nothing.

   While a database's key changes, its pages pass through a file beside it, `<database>.mnemic.key-change`. It takes up to 16 MiB, and is deleted when the change ends. When the disk has no room for it, the start changes nothing. The database keeps the key it had, or still needs both keys when a change was interrupted before. Make room, and start the server again.

4. Check it worked. A database the start could not open is not under the new key alone, so keep the old line. The start logs the database in a row whose message begins `Database '<name>' did not open at the start`. A plugin that refuses its settings as a database opens is not logged that way: the server stops with exit code `2` and an `Invalid server configuration:` line instead, and serves nothing until the setting is fixed ([plugin settings](configuration.md#what-the-server-leaves-at-its-defaults)):

   ```sh
   docker compose logs mnemic \
     | grep "did not open at the start" \
     || echo "Every database opened under the new key"
   ```

   It prints:

   ```text
   Every database opened under the new key
   ```

   Once every database has opened under the new key, the old line may leave the file as far as the databases go. Keep it as long as you keep a backup taken before the rotation, because a backup opens only under the key its database had when it was taken. A server plugin that protects files of its own under the old key may need the line longer, and its own documentation says when the line can go.

**If the power fails or the server is killed during the change**, start the server again with the same key file. The start goes on with the change, and no row is lost, however often it is interrupted. The log says so in a row whose message begins `A change of the storage key was interrupted and goes on`.

**Until the change has ended**, a database needs both keys, and its `.key-change` file. Let no earlier release open it before then: it does not know the file, and pages that only the file holds whole are lost. Going back to the old key works the same way: put its line first again, keep the new key below it, and start the server. One key file serves every database, so each database whose change had ended goes back too, `_master` among them.

**Before a third key**, let the change end or go back. A start with another key first leaves such a database as it is, and refuses it with [`ENCRYPTION_KEY_CHANGE_UNFINISHED`](MqlReference/errors.md#encryption_key_change_unfinished). The message names the new key, which ends the change, and the old one, which goes back. Put one of them first, keep the other below it, and start the server. The old key opens the database as before the change, also when a page is damaged. The new key does not: the start then refuses with a message that names the old key. Once the database has opened, the next key can go first.

**If a page of a database is damaged**, the start refuses the change with [`PAGE_AUTHENTICATION`](MqlReference/errors.md#page_authentication), and the message names the key to put first again. The server serves the other databases, unless the page is in its own database, `_master`: then it ends.

1. Put the old key's line first again, keep the new key below it, and start the server. The damaged database opens as it did before the change. Every other database goes back to the old key too, and changes again in step 3.

   The log names the damaged pages in a row whose message begins `The database goes back to its key with`. When that row asks you to keep a key, leave its line in the file until the pages are repaired or freed. A page that failed because of the disk or the memory of the machine can be read with that key alone.
2. [See to the pages](troubleshooting.md#verify-database-reports-corruption). `RECLAIM ORPHAN PAGES` frees one that nothing uses. No connection can run it in `_master`: stop the server, create an empty file `_master.mnemic.reclaim-orphans` in the data directory, and start the server.
3. Change the key again, to the same new key or to another one.

A start whose key file lists none of the keys the master database was encrypted under exits with code `2`. It prints `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE lists no key the databases of the data directory '/data' were encrypted under (ENCRYPTION_KEY_MISSING): they need the key '<key id>'. Keep every key a database still needs in the file, the current one first.`

A user database whose key the file does not list does not stop the start. The server serves the other databases, and every connect to that one fails with [`ENCRYPTION_KEY_MISSING`](MqlReference/errors.md#encryption_key_missing). The log names it in a row whose message begins `Database 'shop' did not open at the start: MNEMIC_STORAGE_KEY_FILE lists no key the database 'shop'`. Put the key back in the file below the first line, and start the server again. A user database the start cannot open for another reason, such as damage, is logged and left closed the same way.

### What storage encryption refuses

| Situation | What the server does | Code |
|---|---|---|
| `MNEMIC_STORAGE_KEY_FILE` set on a data directory whose databases are plaintext | Exits with code `2` at its start. A database is encrypted only when it is created. | [`ENCRYPTION_DOWNGRADE`](MqlReference/errors.md#encryption_downgrade) |
| No `MNEMIC_STORAGE_KEY_FILE` on an encrypted data directory | Exits with code `2` at its start. | [`ENCRYPTION_KEY_REQUIRED`](MqlReference/errors.md#encryption_key_required) |
| A key file that lists none of the keys the master database was encrypted under | Exits with code `2` at its start. | [`ENCRYPTION_KEY_MISSING`](MqlReference/errors.md#encryption_key_missing) |
| A key file that lists none of the keys a user database was encrypted under | Logs the database at its start and serves the others. Every connect to that database fails. | [`ENCRYPTION_KEY_MISSING`](MqlReference/errors.md#encryption_key_missing) |
| `MNEMIC_STORAGE_KEY_FILE` beside `MNEMIC_WAL_ARCHIVE_URI` | Exits with code `2` before any database opens, because an encrypted database cannot archive its WAL. Point-in-time recovery therefore needs a plaintext data directory on an encrypted volume. | none |
| `RESTORE` of a backup of a plaintext database | Refuses the backup before it stages anything, and the database keeps serving the rows it held. | [`ENCRYPTION_DOWNGRADE`](MqlReference/errors.md#encryption_downgrade) |
| `RESTORE` of a backup encrypted under a key the file does not list | Refuses the backup before it stages anything, and the database keeps serving the rows it held. | [`ENCRYPTION_KEY_MISSING`](MqlReference/errors.md#encryption_key_missing) |

A plaintext backup cannot become a database of an encrypted server, so take the backups an encrypted server restores from that server, and keep each key its backups need in the key file. `RESTORE` refuses a plaintext backup with `The backup is a plaintext database and this database is encrypted, so the backup cannot be restored into it. Restore a backup of an encrypted database.`

A copy of an encrypted data directory can be used beside its original, and a volume can go back to an older snapshot, because every start of the server encrypts with keys of its own. The one exception is a snapshot of a running machine that includes its memory. Resume it once at most: two servers that go on from the same memory encrypt different data with the same keys and counters, and somebody who has both data volumes can learn from that what they hold.

The engine never derives a key from a password.

### The archive key

`MNEMIC_ARCHIVE_KEY_FILE` seals every backup the server writes, the backup of the server's identity, every plugin snapshot and the WAL archive, with or without storage encryption. Each sealed object is encrypted and authenticated with AES-256-GCM under a key derived from the archive key with HKDF-SHA256.

- Keep the archive key file off the data volume and the backups volume, since a sealed backup beside its key reads as plaintext.
- Without the archive key no sealed backup can be restored, so keep a copy away from the Docker host.
- A server with an archive key restores only sealed backups, and refuses a backup written without the key with [`BACKUP_INVALID`](MqlReference/errors.md#backup_invalid).
- A previous key stays listed below the first one for as long as a backup it sealed is kept ([encrypted backups](backup-restore.md#encrypted-backups)).

[Encrypt the databases and seal the backups](installation.md#encrypt-the-databases-and-seal-the-backups) turns it on, and [key files](configuration.md#key-files) gives the file's format.

## Plugins and backups

Install plugins only from trusted sources. Every plugin must declare exact API version `1` and implement the complete current contract. Version validation is not a sandbox or malware check.

A plugin signs a session in without a password only when you list it in `MNEMIC_TRUSTED_SESSION_PLUGINS`, and for `sa`, the user who administers the server, only when `MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS` is also `true`. That setting covers `sa` alone: a user whose grants include `UserAdmin` or another server-wide permission is signed in on the plugin's word as any other user. Such a plugin can act as any user the server holds, so list it only when its documentation asks for it and it authenticates its users at least as well as the server does ([connections and sessions](configuration.md#connections-and-sessions)). The audit trail names the plugin for each sign-in it vouched for.

A listed plugin may also route the sessions clients open on the server to another server. Each client still signs in on the server it reached, and its password is never sent on.

Backups and WAL archives contain user data. Apply the same confidentiality, integrity, retention, and access controls as the live database, and seal them with [the archive key](#the-archive-key). Backup, archive, authentication, and audit records are read only in their version 1 shape ([compatibility](compatibility.md)).

## Reporting a vulnerability

Report a suspected vulnerability privately to [security@mnemic.io](mailto:security@mnemic.io), never in a public forum. Include the affected version and artifact digest, the impact, its prerequisites, a minimal reproduction, and any mitigation you suggest. Remove credentials, private keys and unrelated production data. If a demonstration needs a database, build the smallest synthetic one that reproduces the issue.

Mnemic acknowledges the report, validates its scope and severity, and coordinates a fix and a release with you, crediting you if you want it. Please keep the issue private until a fixed release and upgrade guidance are available. Security fixes are released for the latest 1.x release.

## See also

- [Installation](installation.md)
- [Configuration](configuration.md)
- [Back up and restore](backup-restore.md)
- [Client conventions](Clients/conventions.md#certificate-fingerprints)
- [Users and grants](MqlReference/auth-admin.md)
- [Secure a cluster](Clustering/security.md) — **Enterprise.** Certificates between the servers.
