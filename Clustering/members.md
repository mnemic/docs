# Add, replace and remove servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Grow a cluster, replace a server that is gone for good, move the leadership, and keep a server from leading.

## At a glance

| Task | How |
|---|---|
| [Add a server](#add-a-server) | Start it with the cluster's seeds. It catches up and then votes, by itself. |
| [Replace a server](#replace-a-server) | Remove the old one, then add the new one under a new `cluster.node-id`. |
| [Remove a server](#remove-a-server) | `ALTER CLUSTER REMOVE MEMBER` |
| [Move the leadership](#move-the-leadership) | `ALTER CLUSTER TRANSFER LEADERSHIP` |
| [Keep a server from leading](#keep-a-server-from-leading) | `ALTER CLUSTER SET MEMBER … LEADERSHIP NEVER` |
| Take a server out for a while | [Drain it](operations.md#take-a-server-out-for-maintenance) |

## Before you start

- **Sign in as a [server operator](permissions.md) or as `sa`.** These statements run on the leader, and an ordinary session is there already, whichever server you sign in on. With `cluster.route=local`, sign in on the leader.
- **Check the license.** The cluster takes no more servers than the smallest `maxNodes` among its servers' licenses, and witnesses and learners count ([licensing](../licensing.md)).
- **Look at the members** before and after each step:

  ```sql
  SHOW CLUSTER MEMBERS
  ```

  `SHOW CLUSTER MEMBERS DETAIL` adds how far each is behind, its health and its license ([its columns](views.md)).

## Add a server

1. **Prepare the new server** as you did the others: the add-on, a license, a certificate of its own and the settings ([set up a cluster](setup.md)). Give it:

   ```yaml
   cluster:
     node-id: mnemic-4
     role: voter
     seeds: [mnemic-1.internal:5160, mnemic-2.internal:5160, mnemic-3.internal:5160]
   ```

   Leave `cluster.bootstrap` out, and let the server hold no databases of its own.

2. **Start it.** It joins as a learner, whatever its role. So it cannot cost the cluster its majority while it is new.

3. **Wait.** It receives the data, and the leader makes it a voter as soon as it has caught up. `MemberRole` in `SHOW CLUSTER MEMBERS` then says `voter`.

Until then the leader is degraded with `PROMOTION_PENDING`. If that lasts, the new server is behind, does not answer, or is refused. If it is refused, the leader logs why as `CLUSTER_MEMBERSHIP_CHANGE_REFUSED` (1712), once for each reason, and tries again. If it only waits for another change of the members, that is logged after a minute.

An even number of servers that vote survives no more failures than one fewer. Go from three to five, not to four.

### Choose its role

| `cluster.role` | What happens once it has caught up |
|---|---|
| `voter`, `witness` | The leader promotes it at once, with no statement. It logs `CLUSTER_LEARNER_PROMOTED` (1713). |
| `learner` | It stays a learner: a full copy that does not vote. You can promote it. With `cluster.learners.auto-promotion` on, the leader does so after `cluster.learners.auto-promotion-after` (5 min). |

### Register it beforehand

You can add a server before it starts. It then needs no join token:

```sql
ALTER CLUSTER ADD MEMBER 'mnemic-4' AT 'mnemic-4.internal:5160'
```

For a witness, end the statement with `AS WITNESS`. Whether a server becomes a voter or stays a learner is its own `cluster.role`, not the statement's.

The leader asks who answers at the address. Nothing there is fine: `AddressCheck` says `unreachable`, and the server joins once it runs. Another server there, or one of another cluster, is refused with `CLUSTER_MEMBER_IDENTITY_MISMATCH`.

### Promote and demote

```sql
ALTER CLUSTER PROMOTE MEMBER 'mnemic-4'
```

```sql
ALTER CLUSTER DEMOTE MEMBER 'mnemic-4'
```

Returns:

| NodeId | MemberRole | Index | Term | Leader | Outcome |
|---|---|---|---|---|---|
| `mnemic-4` | `learner` | 138 | 1 | `mnemic-1` | `demoted` |

- **A promotion needs a learner that has caught up.** `CLUSTER_LEARNER_BEHIND` names what it misses.
- **A demoted server stays a learner** until you promote it, whatever its `cluster.role` says.
- **A witness cannot be demoted** (`CLUSTER_KIND_MISMATCH`). Remove it instead.

### Change a role later

Change `cluster.role` on the server and restart it. A learner that is now to be a voter is promoted once it has caught up. A voter that is now to be a learner goes on voting until you demote it, and the leader logs `CLUSTER_CONFIGURED_ROLE_NOT_APPLIED` (1736) to say so.

### Details

A learner has caught up when all of this holds:

- It is within 1,000 log entries of the leader (`cluster.learners.promotion-max-lag`), and within 2 s (`cluster.learners.promotion-max-lag-time`).
- If it holds databases, they show the changes within the same limits.
- It runs the cluster's timing, which it reports as soon as it has it.

The `cluster.learners` settings hold for the whole cluster ([cluster settings](settings.md)). After a change of the leader, a learner may count as behind for a moment, until it has what the new leader stored before it started.

## Replace a server

When a machine is lost for good, take its server out first and put a new one in:

1. Remove the old server:

   ```sql
   ALTER CLUSTER REMOVE MEMBER 'mnemic-3'
   ```

2. Give the new machine a `cluster.node-id` the cluster never had, such as `mnemic-4`, and a certificate for that name.
3. [Add it](#add-a-server). In its `cluster.seeds`, name only the servers that are left. The license counts the addresses there with the new server, so the old one among them can make it refuse to start.
4. Replace the old server's address in `cluster.seeds` on the others, and in your applications' URLs.

To replace a server that still runs, add the new one first and remove the old one once the new one votes. The license must then allow one server more.

## Remove a server

```sql
ALTER CLUSTER REMOVE MEMBER 'mnemic-4'
```

> [!CAUTION]
> A removal is for good. The cluster never takes that `cluster.node-id` again, and refuses it with `CLUSTER_MEMBER_REFUSED`. For a break, [drain the server](operations.md#take-a-server-out-for-maintenance) instead.

A removed machine can come back under a new `cluster.node-id`, with an empty `cluster.data-dir` ([a server's two directories](directories.md)).

When you remove or demote the leader, it finishes the commits under way and hands its leadership to another voter, which runs the change and answers. Writes pause for that moment. If no other voter can take over, the statement fails with `CLUSTER_CHANGE_UNSAFE`.

### Details

- **The answer** is one row: `NodeId`, `MemberRole`, `DesiredRole`, `Index`, `Term`, `NodeAddress`, `AddressCheck`, `Leader` and `Outcome`. `MemberRole` is `none` once a server is removed.
- **All these statements are safe to repeat.** What already holds answers `already-member`, `already-removed`, `already-voter`, `already-witness` or `already-learner`. A repeated `ADD MEMBER` with another address changes nothing, since the server's own join corrects its address.
- **A server may be asked to remove itself.** If it is cut off before the answer reaches it, the statement ends with `CLUSTER_CHANGE_PENDING` after 2 seconds. Look at `SHOW CLUSTER MEMBERS` on the leader.

## Move the leadership

Hand the leadership to a server of your choice, as before you work on the leader's machine:

```sql
ALTER CLUSTER TRANSFER LEADERSHIP FROM 'mnemic-1' TO 'mnemic-2'
```

Returns:

| OldLeader | NewLeader | Term | FrozenUntil | Outcome |
|---|---|---|---|---|
| `mnemic-1` | `mnemic-2` | 2 | NULL | `transferred` |

Without `TO`, the voter that is furthest along takes over.

To keep the old leader from taking it back for a time, have it step down, for at most an hour:

```sql
ALTER CLUSTER STEP DOWN NODE 'mnemic-1' FOR '10m'
```

`ALTER CLUSTER RESUME NODE 'mnemic-1'` ends that time sooner, and so does a restart.

- **Always name the server in a script.** With `FROM` or `NODE`, a repeated statement answers `already-transferred` or `already-stepped-down` and moves nothing. `ALTER CLUSTER TRANSFER LEADERSHIP` and `ALTER CLUSTER STEP DOWN` alone move the leadership again each time.
- **Writes pause** for about 100 ms with the default timing, and up to an election timeout when the other server is slow to take over. A commit is refused with `LEADERSHIP_CHANGED` meanwhile, and the client sends it again.
- **Clients follow.** The old leader ends its sessions, and the clients open new ones ([what an application notices](connect.md#when-an-application-notices-the-cluster)).

### Details

A step-down hands over to a voter that has caught up (`transferred`). With none at once, the leader becomes a follower and the others elect one (`stepped-down`), and `NewLeader` may be NULL. The stepped-down server does not lead while it hears from a leader. A transfer `TO` the leader itself answers `already-leader`.

| Code | When, and what to do |
|---|---|
| `CLUSTER_TRANSFER_TARGET_INVALID` | The target is a learner, a witness or a server that is never to lead. Name another. |
| `CLUSTER_MEMBER_HELD` | The target is drained or stepped down, or its release is newer than the cluster's. The message names the statement that ends it: `RESUME NODE`, or `FINALIZE UPGRADE` ([upgrades](upgrades.md)). |
| `CLUSTER_TRANSFER_TARGET_UNREACHABLE` | The target does not answer, or no voter can take over now. |
| `CLUSTER_TRANSFER_ABANDONED` | The target did not take over in time. The leader leads on, though the target may still take over late. |
| `CLUSTER_CHANGE_IN_PROGRESS` | Another transfer, step-down or drain is under way. |
| `CLUSTER_CHANGE_PENDING` | The outcome is not known. See who leads before you repeat it. |
| `INVALID_VALUE` | The time after `FOR` is no duration, is zero or is more than an hour. |

## Keep a server from leading

Mark a voter that should not take the writes, such as one in a distant region, on weaker hardware, or one kept for backups:

```sql
ALTER CLUSTER SET MEMBER 'mnemic-3' LEADERSHIP NEVER
```

Returns:

| NodeId | Leadership | Outcome | Index |
|---|---|---|---|
| `mnemic-3` | `never` | `set` | 135 |

`LEADERSHIP NORMAL` takes the mark away. The server votes and counts as before, so the cluster survives as many failures as without the mark. The mark outlasts restarts.

- **In a cluster of three, mark at most one.** The cluster refuses marks that would let the marked servers and witnesses form a majority on their own, with `CLUSTER_CHANGE_UNSAFE`.
- **Marking the leader** hands its leadership on. It is refused with `CLUSTER_TRANSFER_TARGET_UNREACHABLE` when no other server could take over now.
- **A witness cannot be marked** (`CLUSTER_KIND_MISMATCH`). It never takes writes anyway.
- **This statement is not passed on to the leader.** On a session that stayed on a follower, it fails with `LEADERSHIP_CHANGED`, naming the leader.

### Details

A marked server stands for election only after the others had their chance. If it wins because they are down, it takes no writes, logs `CLUSTER_LEADERSHIP_DECLINED` (1738), reports `LEADERSHIP_HANDING_OFF`, and hands over as soon as another voter has its whole log. If none can, it logs `CLUSTER_LEADERSHIP_HAND_OFF_STALLED` (1739) after an election timeout, naming each one and why. Bring one back, or let the marked server take writes with `LEADERSHIP NORMAL`. Taking the mark away is refused with `CLUSTER_CHANGE_UNSAFE` when the server's own time limits do not leave room for `cluster.replication.commit-timeout` ([how writes are replicated](replication.md)).

## When a change is refused

Nothing has changed after any of these, except the second:

| Code | What to do |
|---|---|
| `CLUSTER_CHANGE_UNSAFE` | The change would leave too few servers to vote, or none that can take writes. The message says what to do first, such as bring a server back. |
| `CLUSTER_CHANGE_PENDING` | The change may still take effect. Look at `SHOW CLUSTER MEMBERS` before you repeat it. |
| `CLUSTER_CHANGE_IN_PROGRESS` | Another change is under way. Repeat it. |
| `CLUSTER_LICENSE_LIMIT` | A license allows too few servers. The message names it. [Install a larger one](../licensing.md#renew-a-license) on that server. |
| `CLUSTER_MEMBER_UNKNOWN`, `CLUSTER_MEMBER_INVALID` | No server has that name, or it cannot be a name. |

Every code is on [Cluster errors](errors.md).

## Two machines with the same name

Two servers that run with the same `cluster.node-id` and certificate, such as a machine and a copy of its disk, are cut off, both of them. The others report `DUPLICATE_NODE_ID` and log `TRANSPORT_DUPLICATE_PEER_INSTANCE` (1615). The two report `NODE_ID_IN_USE` and log `CLUSTER_NODE_ID_IN_USE` (1784).

1. Stop the one that should not run.
2. Wait 60 seconds. The cluster then takes the other one back by itself (event 1616).
3. To run the second machine as a member of its own, give it a new `cluster.node-id`, a certificate for that name and an empty `cluster.data-dir`. It holds a copy of the databases, so set `cluster.join.discard-local-databases: true` too.

> [!WARNING]
> `cluster.join.discard-local-databases` deletes the databases of that server that the cluster does not hold, and replaces the others with the cluster's.

## See also

- [Run a cluster from day to day](operations.md) — restarts, maintenance and disk space.
- [Set up a cluster](setup.md) — the add-on, the certificates and the settings of a new server.
- [Cluster statements](statements.md) — every `ALTER CLUSTER` statement and what it answers.
- [Who may run cluster statements](permissions.md) — make an account that runs the cluster.
