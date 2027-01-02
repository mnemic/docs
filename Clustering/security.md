# Secure a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Replace the servers' certificates without a stop, decide which certificates the cluster trusts, and get back in when the servers refuse each other.

The servers of a cluster talk to each other over TLS alone, and know each other by their certificates. This page is about those certificates. The certificate a server shows its clients is another one ([security](../security.md)).

## At a glance

| Task | How |
|---|---|
| [Replace a server's certificate](#replace-a-servers-certificate) | Put the new files in place. The server reads them within a minute. |
| [Move to a new authority](#move-to-a-new-authority) | Trust it everywhere, replace the certificates, then drop the old one. |
| [See who is trusted](#see-who-is-trusted) | `SHOW CLUSTER TRUST` |
| [Shut a certificate out](#shut-a-certificate-out) | `ALTER CLUSTER TRUST REVOKE CERTIFICATE` |
| [Get back in](#get-back-in-when-the-servers-refuse-each-other) | A new certificate, or the setting `cluster.recovery.trust-configured-anchors` |
| [Set the files' modes](#set-the-files-modes) | `0640` for a key that root owns, `0700` for `cluster.data-dir` |

A server's settings name its files:

| Setting | File |
|---|---|
| `cluster.tls.certificate-file` | The server's own certificate |
| `cluster.tls.key-file` | Its private key, with `cluster.tls.key-password-file` for the key's password |
| `cluster.tls.trusted-ca-file` | The authorities whose certificates the cluster trusts |
| `cluster.tls.crl-file` | Your authorities' [revocation lists](#use-your-authoritys-revocation-lists), if you publish any |

The examples use the paths of [set up a cluster](setup.md): `/etc/mnemic/tls/node.crt`, `node.key` and `cluster-ca.crt`.

### Which server a statement reaches

An ordinary session runs on the leader, even when you sign in on a follower. For the statements of this page that means:

| Statement | Where it acts | How to sign in |
|---|---|---|
| `ALTER CLUSTER RELOAD CERTIFICATES ON NODE` | On the server it names. | On any server |
| `ALTER CLUSTER RELOAD CERTIFICATES` | On every server, one after another. | On any server |
| `ALTER CLUSTER TRUST …`, `ALTER CLUSTER JOIN TOKEN …` | On the leader, for the whole cluster. | On any server, without `cluster.route=local` |
| `SHOW CLUSTER TRUST`, `SHOW CLUSTER STATUS` | On the server that answers, and they show what that one knows. `ReportedBy` and `NodeId` name it. | On any server for the leader's view. For a follower's own view, add `set.cluster.route=local` to its URL ([look at one certain server](operations.md#look-at-one-certain-server)). |

## Replace a server's certificate

Do this before the certificate ends. No server stops, and no client notices. Take one server at a time:

1. **Make a new certificate and key** for the server, from the same authority and with the same names in it as the old one ([make a certificate for one server](setup.md#a-certificate-for-one-server)).

2. **Copy both to the server**, beside the files in use, and then rename them into place. So the server never reads half a file:

   ```bash no-run
   cd /etc/mnemic/tls
   cp /root/new/mnemic-2.key node.key.new
   cp /root/new/mnemic-2.crt node.crt.new
   chown root:mnemic node.key.new
   chmod 0640 node.key.new
   chmod 0644 node.crt.new
   mv node.key.new node.key
   mv node.crt.new node.crt
   ```

   For [a container](containers.md), do this on its host, with the group `1654` in place of `mnemic`. The container must mount the directory, as that page does. One that mounts the single files goes on seeing the old ones.

3. **Have the server read them now**, as a [server operator](permissions.md), on any server of the cluster:

   ```sql
   ALTER CLUSTER RELOAD CERTIFICATES ON NODE 'mnemic-2'
   ```

   The `Outcome` is `certificate-reloaded`, and `Id` and `NotAfter` are those of the new certificate. `unchanged` means that the server already uses what the files hold. It looks at them every minute by itself.

4. **Check that the others accept it.** An ordinary session asks the leader, which hears from every server:

   ```sql
   SHOW CLUSTER TRUST
   ```

   The row of `mnemic-2` with the `Kind` `member` shows the new `Id` and the `State` `valid`.

5. **Go on with the next server.**

The server checks a new certificate before it uses it. It must name this cluster and this server, allow both TLS server and TLS client use, be valid now, not be revoked, and come from an authority the server trusts. Then the server closes its connections to the others and opens them again at once.

**When the files are wrong**, the running server keeps the certificate it has. Mend them before it restarts, since it then has no old certificate to go back to. The statement fails with `CLUSTER_CERTIFICATE_RELOAD_FAILED` and names the setting to mend. The server's log names the file (event 1775), and its health shows `CERTIFICATE_RELOAD_FAILED` until a reload succeeds, or until the files are again those in use.

### Details

**Every server at once.** `ALTER CLUSTER RELOAD CERTIFICATES` without `ON NODE` has every server read its files, one after another. Each answers a row. One that fails has its code in `Error`, and the rest go on. Run it as `sa` where the cluster has a [witness](permissions.md#a-statement-for-a-witness), which refuses an operator. The private key travels through no statement.

**By itself.** A server looks at its files every `cluster.tls.reload-interval`: one minute by default, from `5s` to `24h`, or never with `0`. The setting changes with a restart. A look that finds nothing new closes no connection.

- A look between the two renames finds a key that does not fit the certificate. That is no fault: the server says nothing, and takes both at the next look. It reports only files that fail twice in a row.
- A file that is cut short is refused, not half used.
- A read from a stalled network mount fails after half the interval, and at most 30 seconds. It is reported at the second look.

**Open sessions go on.** A connection that carries a client's session to the leader stays open on the old certificate, until its sessions end or the old certificate does. New sessions use the new one. A server whose certificate or authority was withdrawn is cut off at once, sessions or not.

**What a changed file does:**

| What changed | What the server does |
|---|---|
| Nothing | Nothing. |
| The certificate, the key or its password | Uses the new certificate, and opens its connections again. Logs `CLUSTER_CERTIFICATE_RELOADED` (1743). |
| Only the authorities or the revocation lists | Closes only the connections it now refuses. The outcome is `trust-reloaded`. |
| A certificate that is refused, together with new authorities or lists | Keeps the old certificate, but takes the authorities and lists. So a revocation counts at once. |
| A file that cannot be read | Keeps everything as it was. |

### Know when a certificate ends

| Time left | What the server does |
|---|---|
| 30 days | Logs `CLUSTER_CERTIFICATE_EXPIRING` (1774) once a day, and `SHOW CLUSTER TRUST` shows `expiring`. |
| 7 days | Logs it as an error, and reports `CERTIFICATE_EXPIRING` in its health. |
| None | Logs `CLUSTER_CERTIFICATE_UNTRUSTED` (1776) and reports `CERTIFICATE_UNTRUSTED`. The others close their connections to it and refuse it until it has a new one. |

It watches its own certificate, the intermediates it sends and every authority it trusts. The metric `mnemic.cluster.tls.certificate.expiry` gives the seconds each has left, for an alert of your own.

## Move to a new authority

Do this before the authority ends, or when its key may be known to others. Start only when `Reachable` in `SHOW CLUSTER MEMBERS DETAIL` is true for every server, and finish each step on **every** server before the next. A server that is away in step 1 refuses the others once they have their new certificates ([how to get it back](#a-server-that-was-away-while-the-authority-changed)).

1. **Trust both.** Put the new authority beside the old one in each server's file, the leader's too:

   ```bash no-run
   cd /etc/mnemic/tls
   cat cluster-ca.crt /root/new/cluster-ca.crt > cluster-ca.crt.new
   chmod 644 cluster-ca.crt.new
   mv cluster-ca.crt.new cluster-ca.crt
   ```

   Run `ALTER CLUSTER RELOAD CERTIFICATES`. Then `SHOW CLUSTER TRUST` lists the new one as an `authority` whose `Source` holds `store`. Go on only when it does. If it does not, event 1681 in the leader's log says why.

2. **Replace the certificates.** Give each server one from the new authority, [as above](#replace-a-servers-certificate). Each member's `Issuer` is then the new authority.

3. **Drop the old one.** When its `UsedBy` in `SHOW CLUSTER TRUST` is NULL, write each server's file again with the new authority alone, and reload. Go on until `SHOW CLUSTER TRUST` lists the old one no more. A server that is away keeps it in the list until [it is back](#a-server-that-was-away-while-the-authority-changed) with its new certificate.

4. **If the old authority's key may be known to others**, revoke its certificate as well, with the PEM text of the old `cluster-ca.crt` in [`ALTER CLUSTER TRUST REVOKE CERTIFICATE`](#shut-a-certificate-out). Then no file can bring it back.

> [!WARNING]
> Never replace a certificate before every server trusts its authority. The server itself would accept it, and all the others would refuse it.

### Details

**The trust store.** The cluster keeps the authorities it trusts in a store that every server holds. Its first leader fills it from its own `cluster.tls.trusted-ca-file`. From then on a server trusts the store alone, also after a restart. A file that lost an authority by mistake so cuts no server off.

- **Only the leader's file changes the store.** The leader brings in what its file gained, and removes what it lost once no member needs it (until then event 1681). Give every server the same file all the same, since any of them may lead.
- **A new server** trusts the store and its own file until it has caught up with the store (event 1691, or 1699 while it cannot).
- **An authority that only a server's file holds** shows as `ignored`, and the server logs `CLUSTER_CONFIGURED_TRUST_DIFFERS` (1777).
- **The store holds at most 16 authorities** of at most 16 KiB each. A file with more fills no store (event 1698). Until the leader's file is mended, each server trusts its own, and a wrong one can cut it off.
- **Every change** is logged on every server as `CLUSTER_TRUST_CHANGED` (1773), with the user who made it.

## See who is trusted

```sql
SHOW CLUSTER TRUST
```

Returns, among other columns:

| Kind | Member | Subject | NotAfter | DaysLeft | State | UsedBy | Source |
|---|---|---|---|---|---|---|---|
| `member` | `mnemic-1` | `CN=mnemic-1` | `2027-12-31 13:09:24 +00:00` | 364 | `valid` | NULL | NULL |
| `member` | `mnemic-2` | `CN=mnemic-2` | `2027-12-31 13:09:24 +00:00` | 364 | `valid` | NULL | NULL |
| `member` | `mnemic-3` | `CN=mnemic-3` | `2027-12-31 13:09:24 +00:00` | 364 | `valid` | NULL | NULL |
| `authority` | NULL | `CN=Mnemic cluster prod authority` | `2036-12-31 13:09:24 +00:00` | 3652 | `valid` | `mnemic-1,mnemic-2,mnemic-3` | `store,file` |
| `join-token` | NULL | NULL | NULL | NULL | `valid` | NULL | `store` |

It needs the permission of a [server monitor](permissions.md), and shows no key, password, token or path. The other kinds are `intermediate`, `revocation` and `revocation-list`. Every column is on [Cluster views](views.md).

| `State` | What it means |
|---|---|
| `valid` | The servers accept it. |
| `expiring` | They do, but it, or an authority it comes from, ends within 30 days. Replace it. |
| `expired`, `not-yet-valid`, `revoked`, `untrusted` | The servers refuse it. |
| `unknown` | The server you asked has not heard from that member. Ask the leader. If it does not know either, the member is down or [refused](#one-server-is-refused). |
| `ignored` | An authority in this server's file that the store lacks. |
| `active`, `unused`, `unverified`, `stale` | Of a [revocation list](#use-your-authoritys-revocation-lists). |

## Change the trust by statement

Statements change the trust store without a file. Run them as `sa` on the leader, where an ordinary session is already. On a session that stayed on a follower they fail with `CLUSTER_NOT_AUTHORIZED`, naming the leader.

```sql
ALTER CLUSTER TRUST ADD CERTIFICATE '-----BEGIN CERTIFICATE-----
...
-----END CERTIFICATE-----'
```

```sql
ALTER CLUSTER TRUST REMOVE '17B251166A4689363BBF4A92065865D5F23690DC2F5419672E3258A584C60F77'
```

An authority is named by its fingerprint, the `Id` in `SHOW CLUSTER TRUST`. OpenSSL prints the same. Its colons are allowed, and so is the whole line it prints, `sha256 Fingerprint=…`:

```bash no-run
openssl x509 \
  -in cluster-ca.crt \
  -noout \
  -fingerprint \
  -sha256
```

Change the servers' files to match. A server that joins with an empty data directory goes by its file until it has the store.

### Shut a certificate out

When a server's key may be in other hands, revoke its certificate:

1. Keep a copy of the old certificate file, `node.crt`. You need its text in step 3, when no server shows the old certificate any more.
2. [Give the server a new certificate](#replace-a-servers-certificate), made with a **new key**. The revocation refuses every certificate for the old key.
3. Revoke the old one with its PEM text, as `sa`:

   ```sql
   ALTER CLUSTER TRUST REVOKE CERTIFICATE '-----BEGIN CERTIFICATE-----
   ...
   -----END CERTIFICATE-----'
   ```

The answer's `Outcome` is `revoked`, and its `Id` is the certificate's fingerprint. The servers close every connection made with it.

**When you cannot wait for a new certificate**, revoke the old one while the server still uses it. Its fingerprint is then enough, the `Id` of the server in `SHOW CLUSTER TRUST`:

```sql
ALTER CLUSTER TRUST REVOKE CERTIFICATE
  '17B251166A4689363BBF4A92065865D5F23690DC2F5419672E3258A584C60F77' FORCE
```

The others then refuse the server until it has a certificate with a new key. The leader cannot be shut out so: [move the leadership](members.md#move-the-leadership) first. A fingerprint that no server shows is refused with `CLUSTER_TRUST_INVALID`, unless that certificate is revoked already. Give the PEM text instead. Do not count on the leader to know a certificate that was replaced: it forgets it when it restarts or the leadership moves.

A revocation holds until you take it back with the fingerprint, also after the certificate has ended:

```sql
ALTER CLUSTER TRUST REMOVE REVOCATION
  '17B251166A4689363BBF4A92065865D5F23690DC2F5419672E3258A584C60F77'
```

### Ask new servers for a token

A server that joins shows a join token beside its certificate, from `cluster.join-token-file` or `cluster.join-token`. The first is the leader's own, and is listed as `bootstrap`. Add another, here one that ends after a week, and give it to the new server:

```sql
-- @token = '<token>'
ALTER CLUSTER JOIN TOKEN ADD @token VALID FOR '168h'
```

```sql
ALTER CLUSTER JOIN TOKEN REMOVE '6f751e8b'
```

- **Make it at random**, with `openssl rand -hex 16`. It has 16 to 1,024 bytes.
- **Bind it as a parameter**, so that it stands in no script. One written in the statement is masked as `'***'` wherever the server records a statement.
- **The answer names its id**, never the token. `SHOW CLUSTER TRUST` lists the ids.
- **`VALID FOR`** takes `1m` to `8760h`. Without it the token holds until you remove it. The cluster holds at most four that have not ended.

A leader restarted with another `cluster.join-token` replaces the `bootstrap` token with it, unless you removed that one. A cluster that never had a token admits any server with a certificate it trusts, until you add one. One that had a token admits nobody once the last is removed or has ended, until you add another.

### Details

- **You cannot lock a server out by mistake.** A removal or revocation that leaves a member untrusted, or one the leader cannot judge, fails with `CLUSTER_TRUST_IN_USE` and names it. `FORCE` at the end goes past that. Even `FORCE` never shuts out the leader or a majority, and never removes the last authority.
- **The answer** is one row: `Outcome`, `Id`, `Subject`, `NotAfter`, `ExpiresAt`, `Index`, and in `Stranded` and `Unknown` the members `FORCE` went past.
- **All are safe to repeat.** What already holds answers `already-trusted`, `anchor-already-removed`, `already-revoked`, `revocation-already-removed`, `token-present` or `token-already-removed`.
- **An authority** is one CA certificate in PEM that is valid now and may sign certificates, without its private key. A key pasted by mistake is refused, and masked wherever the statement is recorded.
- **An authority is removed, not revoked.** The store holds at most 1,000 revocations.
- **A token that does not match.** A member whose own `cluster.join-token` the store does not accept is logged as `CLUSTER_JOIN_TOKEN_MISMATCH` (1744). It stays a member, but could not join again with an empty data directory.
- **A cluster without TLS** has no store, and these statements fail with `CLUSTER_TRUST_UNAVAILABLE`. A server that joins must show the leader's `cluster.join-token`.

## Use your authority's revocation lists

If your authority publishes certificate revocation lists (CRLs), name a file of them in `cluster.tls.crl-file`. A server then refuses each certificate they revoke, and closes the connections of one a new list revokes.

The server never fetches a list. Write the current one to the file on every server, as you write a certificate, and it counts within a minute. One file may hold the lists of all your authorities, as one DER list or any number of PEM blocks.

| `State` | What it means |
|---|---|
| `active` | It counts. |
| `unused` | No certificate of its authority is in use. It counts once one is. |
| `stale` | It counts, but its next update is overdue, so newer revocations are missing. The server reports `CERTIFICATE_REVOCATION_LIST_STALE`. |
| `unverified` | It does not count. An authority of that name is in use, but did not sign the list or may not. The server reports `CERTIFICATE_REVOCATION_LIST_UNVERIFIED`. |

Both problems are logged as `CLUSTER_REVOCATION_LIST_PROBLEM` (1778), once a day.

### Details

A server reads lists of version 1 and 2, signed with RSA or ECDSA over SHA-256, SHA-384 or SHA-512. It refuses the whole file for a delta or indirect list, one limited to some reasons, one with a critical extension it does not know, or one cut short. A certificate on hold counts as revoked.

## Get back in when the servers refuse each other

### One server is refused

The others go on without it. Ask the leader with `SHOW CLUSTER TRUST` what is wrong with its certificate:

| `State` of the member | What to do |
|---|---|
| `expired` | [Give it a new certificate](#replace-a-servers-certificate). The server need not be connected: it reads the files by itself within a minute. |
| `not-yet-valid` | Set the machine's clock right, or make a certificate that is valid now. |
| `revoked` | Give it a certificate with a new key, or take the revocation back. |
| `untrusted` | Give it a certificate from an authority the cluster trusts, or add its authority on the leader with `ALTER CLUSTER TRUST ADD CERTIFICATE`. |
| `unknown`, or `valid` though it is cut off | The leader has not seen its present certificate. Read the logs of both servers. |

The log of a server that refuses another gives the reason (event 1602 or 1603). For a revoked certificate it is one of these:

| Message | What was revoked |
|---|---|
| `the certificate is revoked` | The certificate or its key, by `ALTER CLUSTER TRUST REVOKE CERTIFICATE`. |
| `the certificate is revoked by the revocation list of <issuer>` | The certificate, by [a list](#use-your-authoritys-revocation-lists) of its authority. |
| `the certificate's chain holds the revoked authority <subject> (<fingerprint>)` | An authority it comes from, by statement. |
| `the certificate's chain holds the authority <subject> (<fingerprint>), revoked by the revocation list of <issuer>` | An authority it comes from, by a list. |

A server that is stopped starts even with a certificate that has ended, and takes a new one while it runs. A server that joins with an empty data directory refuses to start when its certificate does not come from an authority in its own file, and names both settings.

### A server that was away while the authority changed

Such a server trusts only the authorities it knew when it stopped. It refuses the others for their new certificates, so it cannot learn of the new authority from them, and no statement on the leader helps. On that server alone:

1. Put in place a certificate from the new authority, and the file `cluster.tls.trusted-ca-file` the other servers have.
2. Set `cluster.recovery.trust-configured-anchors: true`, and restart it. It then trusts its file too, and catches up.
3. Ask it [itself](operations.md#look-at-one-certain-server) with `SHOW CLUSTER TRUST`. When the new authority has a `Source` with `store`, take the setting out and restart it again.

### All of them refuse each other

No leader is elected, so no statement can help. Look at event 1776 in each server's log, and at the dates in the files with `openssl x509 -noout -dates -in <file>`.

**Only the servers' certificates ended**, as when all were made on one day: put a new one from the same authority on each server. The servers read them within a minute and elect a leader. Restart them only if `cluster.tls.reload-interval` is `0`.

**The only authority ended**, or every server got a certificate from an authority the store lacks while it was stopped: let each server trust its own file once more:

1. Make a new authority if the old one ended, and a certificate from it for each server. Put them in place on every server, with the new authority in `cluster.tls.trusted-ca-file`.

2. Set this on **every** server, and restart them all. A server without it goes on refusing the others:

   ```yaml
   cluster:
     recovery:
       trust-configured-anchors: true
   ```

   Each then trusts the authorities of its file beside those of the store. It logs `CLUSTER_TRUST_BREAK_GLASS` (1682) and reports `TRUST_BREAK_GLASS`. They elect a leader, which brings the new authority into the store.

3. Check with `SHOW CLUSTER TRUST` that the new authority has a `Source` with `store`.

4. Take the setting out, and [restart the servers one at a time](operations.md#restart-the-servers-one-at-a-time).

> [!WARNING]
> Keep the setting only for the recovery. While it is on, a server also trusts an authority you removed from the store, if its file still holds it.

If a majority of the servers is lost, not refused, see [recover a cluster that lost its majority](break-glass.md).

## Set the files' modes

On Linux, a server refuses to start with a secret that others may read. The error names the setting, the file, its mode and its owner.

| File | Owner and mode |
|---|---|
| `cluster.tls.key-file`, `cluster.tls.key-password-file`, `cluster.join-token-file` | The server's user with `0600` or `0400`, or root with `0640` or `0440` and the server's group |
| `cluster.tls.trusted-ca-file` | The server's user or root, and writable by the owner alone, such as `0644` |
| `cluster.data-dir` | The server's user, `0700`. Let the server create it. |

A server that runs as root takes secrets of root with `0600` or `0400` only. For a link, the file it points to counts.

**In Docker**, a mounted file keeps its owner and mode from the host. Make it owned by user `1654` with `0600`, or by root and group `1654` with `0440`.

**On Kubernetes**, mount the secret with `defaultMode: 0440`, and set `fsGroup: 1654` with `fsGroupChangePolicy: OnRootMismatch` in the pod's `securityContext`. Put `cluster.data-dir` in a directory inside the volume, never at its mount point. With `Always` instead of `OnRootMismatch`, the kubelet opens the directory's files to the group at each mount.

**On Windows**, nothing is checked. Give the files and the directory an access list that lets in only the server's account and administrators.

### Details

**An unsafe file of authorities.** Whoever may write `cluster.tls.trusted-ca-file` could add an authority every server trusts. So the leader takes nothing from one that its group or others may write, or that another user owns. It logs event 1681 or 1698 with the file, its mode and the remedy, and reports `TRUST_FILE_UNSAFE`. Set the mode with `chmod 644`, and the next look takes the file. Let only root or the server's user write to the directories above it, which the server does not check.

**The data directory.** The server makes its directories `0700` and its files `0600`, whatever the umask, and changes no mode of one it did not make:

| Mode of a directory that exists | What happens |
|---|---|
| `0700` | The server starts. |
| Open to the group, such as `0750` | It starts, and logs `CLUSTER_DATA_DIRECTORY_SHARED` (1779). Run `chmod 700`. |
| Open to others, such as `0755` | It refuses to start (`CLUSTER_STARTUP_REFUSED`). Run `chmod 700`, or name a directory inside it that does not exist yet. |

**On Unix other than Linux**, the server cannot read a file's owner, so a secret must be `0600` or `0400`.

## Rotate the storage key

With [storage encryption](../security.md#data-at-rest), all servers that hold databases share their keys, because each may install a snapshot another one made. A witness has a key of its own. Change the key with two [rounds of restarts](operations.md#restart-the-servers-one-at-a-time):

1. **Give every server the new key**, below the old one in its `MNEMIC_STORAGE_KEY_FILE`. The first line is the key in use, so nothing changes yet. Restart the servers one at a time.
2. **Turn to the new key.** Once every server holds both, move the new key to the first line on each, and restart them one at a time again. Each start writes the databases again under the new key, so it takes longer. Back up first ([what else to know](../security.md#rotate-the-storage-key)).
3. **Remove the old key** only when both of these hold on **every** server with databases:

   - Its databases have the new key. They change at the start of step 2, and no view shows it, so [look in its log for a database that did not open](../security.md#rotate-the-storage-key), as step 4 there says. In [Set up a cluster](setup.md) the log is `journalctl -u mnemic`.
   - The cluster's own files have it: `StorageKeysInUse` in `SHOW CLUSTER STATUS` names the new key alone. It lists the log, the snapshots and the like, and never the databases. Ask each server [itself](operations.md#look-at-one-certain-server). It takes a few writes after the restart, since the log and the snapshots change with the next snapshots.

   Keep the old key as long as you keep a backup from before.

A witness names the key of the other servers in `StorageKeysInUse` too, for the images in its snapshot. It does not need that key in its file.

A server that lacks a key another one uses is reported as `STORAGE_KEY_MISMATCH` (event 1767), which names the key. Give it that key. The report ends with its next message to the leader, or with the next snapshot it installs. The file's format, and how to make a key, are in [rotate the storage key](../security.md#rotate-the-storage-key).

## See also

- [Set up a cluster](setup.md) — make the authority and the first certificates.
- [Who may run cluster statements](permissions.md) — accounts that watch a cluster and accounts that run it.
- [Cluster events](events.md) — what each event in the log means.
- [Security](../security.md) — TLS for clients, credentials, encryption and audit on every server.
