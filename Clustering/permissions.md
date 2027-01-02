# Who may run cluster statements

Available in: **Mnemic Enterprise**, license capability `cluster`.

Make an account that watches a cluster and one that runs it, so that nobody needs `sa` for everyday work.

## Make the accounts

Run these as `sa`. For an account that runs the cluster:

```sql
CREATE ROLE [ClusterOperators] WITH (SERVER_OPERATOR: TRUE);
CREATE USER [ops] WITH PASSWORD '<password>';
GRANT [ClusterOperators] TO [ops];
```

For an account that only reads the cluster's state, such as one for monitoring:

```sql
CREATE ROLE [ClusterMonitors] WITH (SERVER_MONITOR: TRUE);
CREATE USER [monitor] WITH PASSWORD '<password>';
GRANT [ClusterMonitors] TO [monitor];
```

- **Grant the role for the whole server**, as above, without `ON DATABASE`. A grant on a database does not give these permissions, and neither does `[Owner]`.
- **Only `sa` makes or changes such a role** ([server permissions](../MqlReference/auth-admin.md#server-permissions)).
- **Once is enough.** Users, roles and grants reach every server that holds databases. A witness has users of its own ([statements for a witness](#a-statement-for-a-witness)).
- **An operator may do what a monitor may.**

## At a glance

| Account | What it may do |
|---|---|
| Any signed-in user | See which servers there are and which one leads |
| Server monitor | Read the cluster's state, but no data, no secret and nothing about who did what |
| Server operator | Run the cluster: members, leadership, drains, snapshots, certificates, most settings |
| `sa`, the root user | The rest: what can lose a write, change whom the servers trust, or show who did what |

Anyone else is refused with `INSUFFICIENT_PRIVILEGE`, `Permission denied.`, and nothing runs.

## Each statement

| Statement | Who may run it |
|---|---|
| `SHOW CLUSTER MEMBERS`, with or without `ALL` or `AFTER … WAIT …` | Any signed-in user |
| `SHOW CLUSTER POSITION` | A user who may read the session's database |
| `SHOW CLUSTER TRANSACTION` | A user who may write to the session's database |
| `SHOW CLUSTER MEMBERS DETAIL` | Monitor |
| `SHOW CLUSTER STATUS`, `HEALTH`, `TRUST`, `SNAPSHOTS`, `DATABASES`, `INDEX BUILDS`, `PRESERVED`, `SETTINGS`, and `EVENTS` without `DETAIL` | Monitor |
| `ALTER CLUSTER ADD`, `REMOVE`, `PROMOTE` and `DEMOTE MEMBER`, and `SET MEMBER … LEADERSHIP` | Operator |
| `ALTER CLUSTER TRANSFER LEADERSHIP`, `STEP DOWN`, `DRAIN` and `RESUME` | Operator |
| `ALTER CLUSTER CREATE SNAPSHOT` and `COMPACT LOG` | Operator |
| `ALTER CLUSTER RELOAD CERTIFICATES`, `CHECK CONSISTENCY` and `FINALIZE UPGRADE` | Operator |
| `ALTER CLUSTER REINSTALL NODE`, without `FORCE` or `WITHOUT PRESERVE` | Operator |
| `ALTER CLUSTER SET` and `RESET` of [most settings](#settings), and `SET AUTO PROMOTION` | Operator |
| Making a collection synchronous | Operator |
| `ALTER CLUSTER SET` and `RESET` of the [settings `sa` keeps](#settings) | `sa` |
| Making a collection asynchronous, or resetting its mode | `sa` |
| `ALTER CLUSTER REINSTALL NODE` with `FORCE` or `WITHOUT PRESERVE`, and `DROP PRESERVED` | `sa` |
| `ALTER CLUSTER CLEAR CONSISTENCY ALARM` | `sa` |
| `ALTER CLUSTER TRUST …` and `ALTER CLUSTER JOIN TOKEN …` | `sa` |
| `SHOW CLUSTER LOG`, `SHOW CLUSTER EVENTS … DETAIL`, `SHOW CLUSTER ROLLBACK` and `EXPORT CLUSTER ROLLBACK` | `sa` |

### Settings

| Who may change it | Setting |
|---|---|
| `sa` | `cluster.timing.lease`, `cluster.timing.lease-drift-ppm`, `cluster.replication.mode`, `cluster.replication.commit-timeout`, the two `cluster.follower-reads` settings, `cluster.recovery.auto-reinstall`, `cluster.recovery.auto-reinstall-delay`, `cluster.recovery.auto-reinstall-limit` |
| Operator | Every other setting that holds for the whole cluster: the heartbeat and the election timeout, `cluster.transfer-on-stop`, `cluster.replication.max-batch-bytes`, `cluster.replication.index-build-quorum`, `cluster.recovery.max-concurrent-reinstalls`, `cluster.upgrade.auto-finalize`, and the settings under `cluster.snapshots`, `cluster.log`, `cluster.learners` and `cluster.consistency-check` |

A statement that names settings of both kinds needs `sa`. The settings `sa` keeps decide whether a failover can lose a write, how long a commit may stay in doubt, how old a read may be, and when a server replaces its own data.

## Which server a statement runs on

You can run an operator's statement on any server that holds databases. The server passes it to the one it is for: the leader, or the one it names. There the user is checked again, against that server's own users and grants.

Run `sa`'s statements on the right server yourself, since a server cannot verify over the wire that a user of another one is `sa`:

- **On the leader** for settings, trust, join tokens, a collection's mode and the consistency alarm. An ordinary session is there already.
- **On the server it names** for a forced reinstall and `DROP PRESERVED`. [Stay on that server](connect.md#stay-on-one-server) as you sign in.

### A statement for a witness

On a session of its own, a witness answers `SHOW CLUSTER …` but refuses `ALTER CLUSTER …` with `CLUSTER_CHANGE_NOT_ON_WITNESS`. So sign in on another server and name the witness, as in `ALTER CLUSTER RELOAD CERTIFICATES ON NODE 'mnemic-3'`. The witness checks the user against its own users, which do not include your operators, and refuses them with `CLUSTER_NOT_AUTHORIZED`. Run such a statement as `sa`, which every server has.

### Details

A server that is a moment behind may still decide by a user's old password or grants. So a statement is passed on only when both servers are up to date with them:

| Code | When, and what to do |
|---|---|
| `CLUSTER_NOT_AUTHORIZED` | The server that would run it finds that the user lacks the permission, or cannot verify that the user is `sa`. Nothing ran. |
| `CLUSTER_SERVER_STATE_BEHIND` | The server you are on lacked a change of users or grants that the other already has. Nothing ran. Run it again, which clients that follow the cluster do by themselves. |
| `CLUSTER_NODE_UNAVAILABLE` | The server you are on is not ready, or its users have not been brought up to date for longer than `cluster.replication.commit-timeout` (7 s). Or the other cannot look the user up now. Nothing ran. Run it again, or on another server. |
| `CLUSTER_AUTHORIZATION_FAILED` | Looking the user up failed on the other server, whose log says why. Repeating it does not help. |

A statement that names the server you are on always runs there, by the grants that server has, so that you can repair one that is cut off. Until it hears from the leader again, a password changed meanwhile still signs in on it.

## See also

- [Users and grants](../MqlReference/auth-admin.md) — users, roles and permissions on every server.
- [Cluster statements](statements.md) — what each statement does and answers.
- [Secure a cluster](security.md) — certificates and trust between the servers.
