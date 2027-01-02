# Clusters

Available in: **Mnemic Enterprise**, license capability `cluster`.

Keep your databases available when a server fails, by running several servers that hold the same data.

A cluster is a group of Mnemic servers, most often three. One of them, the **leader**, takes the writes. The others, the **followers**, receive every change and hold a full copy of the databases. When the leader fails, the followers elect a new one among themselves, and your applications go on.

This page explains how that works and what you need for it. You need to know nothing about clusters to read it.

## What happens to a write

An application writes to the leader. The leader sends the change to the followers, and answers the application once a majority of the servers holds it. In a cluster of three, two servers are a majority, so the write is safe on two machines before the application hears that it succeeded.

That is the default. A collection can be made asynchronous instead. With a further setting turned on, its writes are answered sooner, and a failover can lose the last of them ([how writes are replicated](replication.md)).

Because of the majority, a cluster has an odd number of servers that vote. With three, any one can fail, and the two that remain are still a majority. With five, any two can.

| Servers that vote | A majority | How many can fail |
|---|---|---|
| 3 | 2 | 1 |
| 5 | 3 | 2 |

A cluster that has lost its majority takes no writes until a server comes back. It never guesses, since two halves that both took writes would end up with different data.

## What happens when a server fails

- **A follower fails.** The leader and the other followers go on. When the server is back, it receives what it missed.
- **The leader fails.** The others notice that they hear nothing from it, and elect a new leader. With the default settings a new one leads within about a second. A write that arrives meanwhile waits, or is refused with an error that says it can be sent again.
- **You restart a server on purpose**, as for an upgrade. Restart one at a time, and the leader last. The cluster keeps its majority all the way.

Nobody has to do anything for another server to take over.

## The kinds of server

| Kind | Holds the databases | Votes | Use it for |
|---|---|---|---|
| Voter | Yes | Yes | The servers of an ordinary cluster. One of them leads. |
| Witness | No, only the log of recent changes | Yes | The third server where only two machines are to hold the databases. |
| Learner | Yes | No | A further copy. A new server is also a learner until it has caught up. |

## What your application notices

Nothing, in the everyday case. Every Mnemic client works with a cluster as it is. Give it the addresses of the servers, and it finds the leader and follows it when another server takes over ([several servers](../Clients/server-groups.md)):

```text
tcps://app:secret@mnemic-1.example.com,mnemic-2.example.com,mnemic-3.example.com/shop
```

A client that knows only one of the servers works too. A follower hands the session on to the leader.

### Reads on the followers

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

By default the leader answers the reads as well. With follower reads turned on, an application can send its reads to the followers, which takes load off the leader. Each read says whether it must be current or how old its data may be ([where reads go](../Clients/server-groups.md#choose-where-reads-go)).

## What you need

- **Three machines** with a local disk each, that reach each other by name. A server of a cluster runs on Linux and on Windows Server 2022 or later, not on macOS.
- **The add-on** on every server, in the release that belongs to the server's.
- **[A license](../licensing.md)** on every server that grants the capability `cluster` for at least as many servers as the cluster has. Witnesses and learners count too.
- **A certificate** for each server. The servers talk to each other over TLS alone and know each other by their certificates.
- **An open port** between the servers, 5160 by default, beside port 5150 for the clients.

## What a cluster does not do

- **It is no backup.** A `DROP DATABASE` or a wrong `UPDATE` reaches every server within milliseconds. [Back up a cluster](backups.md) too.
- **It does not make writes faster.** One server takes them all, and each waits for a majority.
- **It does not divide the data.** Every voter and learner holds all of it.
- **It has no point-in-time recovery of its own.** A server in a cluster refuses a [restore to an instant](../wal-archiving-pitr.md) with `CLUSTER_OPERATION_NOT_REPLICATED`, since it would set that server apart from the others.

## Next steps

- [Set up a cluster](setup.md) — from three empty machines to a running cluster, step by step.
- [Run a cluster in containers](containers.md) — or try one on your own machine.
- [Connect an application](connect.md) — give it the addresses of the servers.
- [Run a cluster from day to day](operations.md) — restarts, load balancers and disk space.
- [Editions](../editions.md) — see what else Mnemic Enterprise adds, and what every server has.
- [Several servers](../Clients/server-groups.md) — connect an application, and choose where its reads go.
- [Server groups](../Protocol/server-groups.md) — read what a server tells a client about its cluster.
