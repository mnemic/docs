# Licensing

Available in: **Mnemic Enterprise**.

Install a license for Mnemic Enterprise, see what it grants, renew it without a restart, and know what happens when it ends.

A license is a file. It says which features the add-on may run, called capabilities, for how many servers and until when. A server without the add-on needs none.

## At a glance

| Question | Answer |
|---|---|
| Where is it installed? | On every server of a cluster, at the path that `license.file` names. The servers may share one license. |
| What does it grant? | [`SHOW LICENSE`](#see-what-a-server-is-licensed-for) says. |
| How do you renew it? | Overwrite the file and run [`ALTER LICENSE RELOAD`](#renew-a-license). No restart is needed. |
| When are you warned? | In the log from 30 days before the end, and in the server's health from 7 days before it. |
| What happens at the end? | A running server goes on with everything it does. A server in a cluster [may restart for 30 days](#restart-after-the-license-ended). |

## Capabilities

| Capability | Turned on by | Limit |
|---|---|---|
| `cluster` | `cluster.enabled: true` ([clusters](Clustering/README.md)) | `maxNodes`, the most servers the cluster may have. Those that vote, witnesses and learners all count. |
| `follower-reads` | `cluster.follower-reads.enabled: true` ([read on the followers](Clustering/follower-reads.md)) | None |

A feature runs only when the license grants it and its setting is on. What a license grants and you do not turn on stays off.

## Install a license

[Set up a cluster](Clustering/setup.md) covers this for a new cluster. For one server:

1. Copy the license to the server, for example as `/etc/mnemic/license.lic`. It starts with `-----BEGIN MNEMIC LICENSE-----`. A license is not tied to a machine, so whoever has a copy can use it. Let only the server read it:

   ```sh
   chown root:mnemic /etc/mnemic/license.lic
   chmod 0640 /etc/mnemic/license.lic
   ```

   In a container, the server's user has the id `1654` ([containers](Clustering/containers.md)).

2. Name it in the add-on's [settings](Clustering/settings.md#set-a-setting):

   ```yaml title="enterprise.yaml"
   license:
     file: /etc/mnemic/license.lic
   ```

3. Check the license and the settings before you start the server. Run the server's command with `--check-config` added, as in [the setup](Clustering/setup.md#4-write-the-settings). It starts nothing, so you can run it beside a running server.

4. Start the server. Its log says `LICENSE_LOADED` (1510), with the id of the license, its dates and the capabilities in use.

### If the server refuses to start

A server that is to run a feature its license does not cover ends with exit status 2, and says why:

```text
Invalid server configuration: Mnemic Enterprise refused to start: the license does not cover a
configured feature:
  - cluster.enabled (file /etc/mnemic/enterprise.yaml:5:12) needs the license capability 'cluster',
    but no valid license is installed: license file '/etc/mnemic/license.lic' does not exist
```

Each line names a setting, where it stands, the capability it needs and the reason. The reason is one of these:

- The file does not exist, cannot be read, or is a directory.
- The license has ended, or is not valid yet.
- The license was altered, is revoked, or is signed by a key that this server does not trust.
- The license does not grant the capability, or has a limit that this release does not know.
- The settings name more servers than `maxNodes` allows.

Mend every line and start again. Without the setting that needs the license, the server starts as one outside a cluster, unless it [belongs to a cluster](Clustering/setup.md#what-a-start-does).

On Windows with [audit](security.md#audit) on, `--check-config` is refused while the server runs. Stop the server for it.

## See what a server is licensed for

```sql
SHOW LICENSE
```

It returns a row for each capability. This is the first one, printed with `--format expanded`:

```text
Capability               | cluster
State                    | granted
InUse                    | true
Limits                   | maxNodes=3
Reason                   | in use since the server started, with maxNodes=3
Status                   | valid
LicenseId                | acme-1
Customer                 | Acme
CustomerId               | acme
NotBefore                | <instant>
NotAfter                 | <instant>
Development              | false
UnrecognizedCapabilities |
Detail                   | license 'acme-1' is valid until <instant>
```

| Column | Meaning |
|---|---|
| `Capability` | `cluster` or `follower-reads` |
| `State` | `granted`, `not-licensed`, or `unenforceable` for a limit this release does not know, which leaves the capability off. It is `not-licensed` too while the license is ended, revoked or invalid. |
| `InUse` | Whether the server started with the capability. It stays so until the server stops. |
| `Limits` | The limits of a valid license, such as `maxNodes=5` |
| `Reason` | Why the capability is in its state, and whether a change waits for the next start |
| `Status` | `valid`, `expiring` (within 30 days), `expired`, `revoked`, `invalid` or `none` |
| `LicenseId`, `Customer`, `CustomerId`, `NotBefore`, `NotAfter` | The license itself. Empty when there is none. |
| `Development` | `false` for a license you bought |
| `UnrecognizedCapabilities` | Capabilities of the license that this release does not know and ignores |
| `Detail` | The status in a sentence: the end, or what is wrong |

The statement shows the license of the server that answers, which is the leader when you connect to a follower. In a cluster, `SHOW CLUSTER MEMBERS DETAIL` shows the license of every server ([cluster views](Clustering/views.md)).

### Let an account see the license

`sa` may run `SHOW LICENSE`, and so may an account with a role that has `SERVER_MONITOR` or `SERVER_OPERATOR`, granted for the whole server. A grant on a database is not enough, and neither is `[Owner]`. To make an account for your monitoring, run as `sa`:

```sql
CREATE ROLE [LicenseMonitors] WITH (SERVER_MONITOR: TRUE);
CREATE USER [monitoring] WITH PASSWORD 'choose-a-password';
GRANT [LicenseMonitors] TO [monitoring];
```

With `SERVER_OPERATOR: TRUE` instead, the account may reload the license too.

## Renew a license

On each server, one after the other:

1. Overwrite the license file with the new one.
2. Open [the shell](shell.md) on that server, as `sa` or an account with `SERVER_OPERATOR`. In a cluster, stay on the server itself with `direct=true` and `set.cluster.route=local`, since a session on a follower otherwise goes to the leader. `curl http://127.0.0.1:5151/tls` prints the fingerprint:

   ```sh
   mnemic-shell "tcps://sa@localhost/?direct=true&set.cluster.route=local&fingerprint=<fingerprint>"
   ```

3. Load the new license:

   ```sql
   ALTER LICENSE RELOAD;
   ```

   It prints the license that is in force on this server now:

   ```text
    Outcome  | Status | LicenseId | NotAfter  | Message
   ----------+--------+-----------+-----------+-----------------------------------------------
    reloaded | valid  | acme-2    | <instant> | license 'acme-2' reloaded: license 'acme-2' …
   ```

The log says `LICENSE_RELOADED` (1516), and a warning that the license ends is gone.

When the new license is not valid, or does not grant everything the server runs with, the statement fails with [`LICENSE_RELOAD_REFUSED`](Clustering/errors.md#license_reload_refused) and the reason. The license that was in force stays, and the log says `LICENSE_RELOAD_REJECTED` (1517).

### Details

- **A new capability** takes effect at the next start of the server, with its setting on. `SHOW LICENSE` says so in `Reason`.
- **A new `maxNodes`** takes effect at once, so a cluster can grow without a restart. A lower one is refused while the cluster has more servers than it allows. Remove the servers first, and then reload. A server that cannot reach its leader refuses a lower one too, and says so.
- **`follower-reads` counts as in use** on every server of a cluster whose license grants it, even while `cluster.follower-reads.enabled` is `false`. So a new license without it is refused by the reload. To give the capability up, turn follower reads off, install the new license on each server and restart it.

## What happens when a license ends

The server checks its license every hour. Nothing stops when it ends:

| When | What you see |
|---|---|
| 30 days before | `LICENSE_EXPIRING` (1512) in the log, at most once a day |
| 7 days before | The health check `license` is degraded with `LICENSE_EXPIRING_SOON`. |
| At the end, plus 5 minutes for clocks that differ | `LICENSE_EXPIRED` (1513) in the log and in the health check. The server goes on with every feature it started with, stays ready and takes writes. |
| At the next start | A server outside a cluster with a licensed feature turned on refuses to start. A server in a cluster has 30 days more. |

A license that is revoked (`LICENSE_REVOKED`, 1514) or that this server stops accepting for another reason (`LICENSE_INVALIDATED`, 1515) also changes nothing for a running server, but has no 30 days: the next start is refused. In each case, [install a new license](#renew-a-license), which clears the state without a restart.

A license that is not valid yet is checked again when it begins. The log then says `LICENSE_VALID` (1520), and its capabilities take effect at the next start.

### Restart after the license ended

For 30 days after the end, a server that is in a cluster may still restart, as after a crash or an update of its machine. It runs with `cluster` alone and the `maxNodes` of the license. Follower reads are off on it.

- Each such start logs `LICENSE_EXPIRED` with the day on which the 30 days end.
- The health check `license` is unhealthy with `LICENSE_RESTART_GRACE` and that day. The server stays ready.
- The leader reports the server as `MEMBER_LICENSE_INVALID` ([health reasons](Clustering/health.md)).
- A server that would form a new cluster or join one is refused. So is one that was removed from its cluster while it was down.
- A reload never installs a license that has ended. A reload of a renewed one ends the state without a restart.

> [!IMPORTANT]
> Never let an orchestrator restart a server because of the health check `license`. It would restart it again and again, until the 30 days are over and the start is refused. Use `/health/live` for that ([health and metrics](operations.md#health-and-metrics)).

## How many servers a cluster may have

Every server of a cluster counts, whether it votes or not. Each has its own license file, and the smallest `maxNodes` among them is the limit of the cluster. `SHOW CLUSTER STATUS` shows it in `NodeLimit`, and the server that sets it in `NodeLimitSetBy`.

To add a server beyond the limit, first install a license with a higher `maxNodes` on every server that has a lower one, and [reload it](#renew-a-license) there. Then [add the server](Clustering/members.md).

| What you see | What to do |
|---|---|
| A new server does not start and names `license.file` | Its own license is not valid, or allows too few servers. Install one that allows the new size on the new server. |
| [`CLUSTER_LICENSE_LIMIT`](Clustering/errors.md#cluster_license_limit), or a new server that keeps asking and logs `CLUSTER_JOIN_UNDECIDED` | Another server's license allows too few. The message names it. |
| [`CLUSTER_LICENSE_UNKNOWN`](Clustering/errors.md#cluster_license_unknown) | The leader has not heard a server's license yet, as in the first moments after its start. Try again. Remove a server that is gone for good. |
| `LICENSE_LIMIT_EXCEEDED` in the health of the leader | The cluster has more servers than a license allows, as after a restart with another file. Everything goes on. The log names the server, as `CLUSTER_NODE_LIMIT_EXCEEDED`. |
| `MEMBER_LICENSE_EXPIRING` or `MEMBER_LICENSE_INVALID` in the health of the leader | A server's license ends within 7 days, or is not valid. The message names it. |

### Details

- A server whose license ended or was revoked still counts, and blocks no change. So you can add its replacement before you remove it.
- A learner gets its vote only while its own license is valid and allows the size of the cluster, or ended at most 30 days ago. A revoked license never does.
- Every server knows the license of every other one: its id, status, end, capabilities and `maxNodes`. The name of the customer is not passed on.
- Turning follower reads on for a cluster is refused while a server that holds the databases lacks the capability. A server that comes without it serves no reads as a follower and is degraded.

## Stop trusting a license

If a license got into the wrong hands, let your servers refuse it. Write its id into a file, one id on a line, and name the file with `license.revocation-file`:

```text title="revoked-licenses.txt"
# replaced by acme-2
acme-1
```

A running server reads the file at `ALTER LICENSE RELOAD`, and any other at its start. Name the file only once it exists: a file that is missing, is larger than 16 MiB or holds a line that is no license id makes every license count as invalid at a start. A reload with such a file is refused, and the server keeps what it had.

A release of Mnemic Enterprise can refuse a license too, for example one that leaked. The first start after the upgrade then fails with `license '<id>' is revoked by this release`. Ask for a new license, and install it before you upgrade.

## Watch the license

These metrics stand on the [diagnostics listener](operations.md#health-and-metrics) at `/metrics`, unless `observability.metrics.enabled` is `false`:

| Metric | Meaning |
|---|---|
| `mnemic_enterprise_license_expiry_seconds` | Seconds until the license ends, negative after the end |
| `mnemic_enterprise_license_valid` | `1` while the license is valid, otherwise `0` |
| `mnemic_enterprise_license_status{status="…"}` | `1` for the status the license has, `0` for the others |
| `mnemic_enterprise_license_capability_in_use{capability="…"}` | `1` for each capability the server started with |

Alert when `mnemic_enterprise_license_expiry_seconds < 14 * 86400`, which is 14 days before the end. The health check is at `/health/license`.

## A server with the add-on and no license

With the add-on installed and none of its settings given, a server needs no license and behaves as without the add-on. It logs `ENTERPRISE_INACTIVE` (1503), `LIST PLUGINS` lists Mnemic Enterprise, and `SHOW LICENSE` answers `not-licensed`.

## See also

- [Editions](editions.md) — what Mnemic Enterprise adds.
- [Set up a cluster](Clustering/setup.md) — from three machines to a running cluster.
- [Cluster settings](Clustering/settings.md) — `license.file` and every other setting.
- [Cluster events](Clustering/events.md) — every event of the license in the log.
