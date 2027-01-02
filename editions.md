# Editions

See what every Mnemic server does, and what the add-on Mnemic Enterprise adds to it.

- Free is Mnemic: the server with its tools and clients. It is complete on its own: one server that holds your databases, with backup, encryption, audit and every client.
- Enterprise is Mnemic with the add-on Mnemic Enterprise, which the same server loads. It lets several servers hold the same data as one cluster, so that another takes over when one fails. You get it as a [container image](Clustering/containers.md), or as an add-on for a server you have ([set up a cluster](Clustering/setup.md)).

## How this manual marks them

The manual covers both. A page or a section that needs the add-on says so under its heading, with the capability its license must grant:

```text
Available in: Mnemic Enterprise, license capability `cluster`.
```

A row or an item that needs it carries the word "Enterprise". What has no mark is in every edition.

## Compare the features

### Data and queries

| Feature | Free | Enterprise | License capability |
|---|---|---|---|
| [MQL](MqlReference/README.md): queries, writes, transactions and schema | Yes | Yes | None |
| [Temporal collections](MqlReference/temporal.md), read as they were at any instant | Yes | Yes | None |
| [Vector search](MqlReference/vectors.md) | Yes | Yes | None |
| [Change notifications](MqlReference/subscriptions.md) | Yes | Yes | None |

### Clients and tools

| Feature | Free | Enterprise | License capability |
|---|---|---|---|
| [Clients](Clients/README.md) for all seven languages | Yes | Yes | None |
| [Studio](studio.md) and [the shell](shell.md) | Yes | Yes | None |

### Security

| Feature | Free | Enterprise | License capability |
|---|---|---|---|
| [Users and roles](MqlReference/auth-admin.md) | Yes | Yes | None |
| TLS and [mutual TLS](security.md#mutual-tls) | Yes | Yes | None |
| [Encryption at rest](security.md#data-at-rest) | Yes | Yes | None |
| [Audit](security.md#audit) | Yes | Yes | None |

### Operation

| Feature | Free | Enterprise | License capability |
|---|---|---|---|
| [Backup and restore](backup-restore.md) | Yes | Yes | None |
| [Point-in-time recovery](wal-archiving-pitr.md) | Yes | On a server outside a cluster | None |
| [Health and metrics](operations.md#health-and-metrics) | Yes | Yes | None |

### High availability

| Feature | Free | Enterprise | License capability |
|---|---|---|---|
| [Clusters](Clustering/README.md): several servers that hold the same data **Enterprise** | No | Yes | `cluster` |
| [Failover](Clustering/README.md#what-happens-when-a-server-fails): another server takes over by itself **Enterprise** | No | Yes | `cluster` |
| [Clients that find the leader](Clients/server-groups.md) and follow it **Enterprise** | No | Yes | `cluster` |
| [Reads on the followers](Clustering/follower-reads.md) **Enterprise** | No | Yes | `cluster` and `follower-reads` |
| [Asynchronous commits](Clustering/replication.md), chosen for a collection **Enterprise** | No | Yes | `cluster` |
| [Upgrades](Clustering/upgrades.md) one server at a time, while the cluster goes on **Enterprise** | No | Yes | `cluster` |
| [A check](Clustering/consistency-check.md) that every server holds the same data **Enterprise** | No | Yes | `cluster` |
| [Statements](Clustering/statements.md), [views](Clustering/views.md), events and metrics of a cluster **Enterprise** | No | Yes | `cluster` |

## What a license does

A feature of Mnemic Enterprise runs only under a license that grants its capability, and only when a setting turns it on. A server whose settings turn on a feature that its license does not grant refuses to start, and says which setting needs which capability.

With the add-on installed and nothing of it configured, a server has no licensed feature and checks no license. It works as a server without the add-on does. [Licensing](licensing.md) says how to install and renew a license.

## Get Mnemic Enterprise

Write to [enterprise@mnemic.io](mailto:enterprise@mnemic.io) for a license, or for one to try it with for 30 days.

## Next steps

- [Quickstart](quickstart.md) — start a server and run a first program.
- [Clusters](Clustering/README.md) — **Enterprise.** See how several servers keep your databases available.
- [Limitations](limitations.md) — read what Mnemic does not do.
