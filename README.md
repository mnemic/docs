# Mnemic documentation

Keep your application's documents in typed collections, read those that keep their history as they were at any instant, and get notified when they change.

Mnemic is a document database server, and MQL is the one language that every client, tool and administrator speaks to it. Clients exist for .NET, TypeScript, Python, Go, Java, Rust and PHP. New to Mnemic? Start with the [quickstart](quickstart.md), continue in your language's guide, then take [a tour of MQL](MqlReference/tour.md).

The manual covers Mnemic and its add-on, Mnemic Enterprise. What needs the add-on is marked, and what is not marked is in every edition ([editions](editions.md)).

## Start here

- [Quickstart](quickstart.md) — start a server in a container and run a first program against it.
- [Installation](installation.md) — run the server for real: release tags, a compose file, certificates and secrets.
- [Studio](studio.md) — browse databases and run statements in a browser or on the Windows desktop.
- [The shell](shell.md) — run statements from a terminal, by hand or from a script.

## Build an application

- [Clients](Clients/README.md) — the seven clients, what they share and how they connect.
- [.NET](Clients/DotNet/README.md) — classes mapped to collections and LINQ queries, on .NET 11.
- [TypeScript](Clients/TypeScript/README.md) — on Node.js 22.12 or later, Bun, Deno and Cloudflare Workers.
- [Python](Clients/Python/README.md) — blocking or asyncio, on CPython 3.11 or later.
- [Go](Clients/Go/README.md) — with context cancellation, on Go 1.26 or later.
- [Java](Clients/Java/README.md) — a blocking API made for virtual threads, and Kotlin with coroutines, on Java 21 or later.
- [Rust](Clients/Rust/README.md) — async on tokio or blocking, on Rust 1.88 or later.
- [PHP](Clients/PHP/README.md) — from a script, a request or a worker, on 64-bit PHP 8.3 or later.
- [Concepts](MqlReference/concepts.md) — documents, collections, versions and transactions, explained.
- [The sample database](MqlReference/sample-database.md) — `shop`, the database every example runs on.
- [A tour of MQL](MqlReference/tour.md) — learn the language by building a small bookshop database, statement by statement.
- [Coming from SQL](MqlReference/coming-from-sql.md) — what reads like SQL in MQL, and what differs.
- [Recipes](MqlReference/examples.md) — worked statements for common tasks.
- [MQL reference](MqlReference/README.md) — every statement, function and rule, grouped by task.

## Run a server

- [Configuration](configuration.md) — every setting the server reads, with its default.
- [Operations](operations.md) — run one server: its data directory, users for applications, health and metrics.
- [Back up and restore](backup-restore.md) — back up databases and the server's identity, and restore them.
- [Point-in-time recovery](wal-archiving-pitr.md) — archive the write-ahead log and restore a database to any instant.
- [Security](security.md) — certificates and their fingerprints, mutual TLS, encryption at rest and audit.
- [Upgrade](upgrade.md) — move to a new release, and roll back by restoring a backup.
- [Troubleshooting](troubleshooting.md) — look up the message you see and what fixes it.

## Run a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

- [Clusters](Clustering/README.md) — several servers that hold the same data: how another takes over when one fails, and what you need.
- [Set up a cluster](Clustering/setup.md) — from three empty machines to a running cluster, step by step.
- [Run a cluster in containers](Clustering/containers.md) — the image, its volumes and ports, and three servers in Docker or Kubernetes.
- [Connect an application](Clustering/connect.md) — the address each server tells its clients, and what an application notices.
- [Read on the followers](Clustering/follower-reads.md) — take reads off the leader, current or up to an age you choose.
- [Run a cluster from day to day](Clustering/operations.md) — readiness, load balancers, maintenance and restarts one server at a time, snapshots and disk space.
- [Add, replace and remove servers](Clustering/members.md) — grow a cluster, and move leadership.
- [Back up and restore a cluster](Clustering/backups.md) — what to back up and how often, and how to restore one database or all.
- [Upgrade a cluster](Clustering/upgrades.md) — move to a new release one server at a time, and keep the way back open.
- [Secure a cluster](Clustering/security.md) — certificates between the servers, who is trusted, and file permissions.
- [Who may run cluster statements](Clustering/permissions.md) — accounts that watch a cluster and accounts that run it.
- [Monitor a cluster](Clustering/monitoring.md) — what to alert on first, and every metric.
- [Health reasons](Clustering/health.md) — look up why a server reports that it is degraded or unhealthy.
- [Cluster events](Clustering/events.md) — look up an event of the cluster, its connections or its license in the log.
- [Replication events](Clustering/replication-events.md) — look up an event of a database's replication in the log.
- [Repair a server that stopped](Clustering/recovery.md) — a server that stopped applying changes, ran out of disk or stalls.
- [Check that every server holds the same data](Clustering/consistency-check.md) — the check that compares the copies, and what to do when they differ.
- [Recover writes a failover lost](Clustering/lost-writes.md) — list and export the writes that a failover or a forced start lost.
- [A server's two directories](Clustering/directories.md) — what each holds, what a start does when one is lost, and how a server leaves a cluster.
- [Recover a cluster that lost its majority](Clustering/break-glass.md) — start again from one server, and reset a lost root password.
- [Cluster settings](Clustering/settings.md) — every setting, with its default, range and variable.
- [How writes are replicated](Clustering/replication.md) — when a commit is safe, synchronous and asynchronous collections, and what a write waits for.
- [Build an index in a cluster](Clustering/index-builds.md) — how the servers build an index together, and how to follow a build.
- [Cluster statements](Clustering/statements.md) — every `ALTER CLUSTER` statement, where it runs and what it answers.
- [Cluster views](Clustering/views.md) — every `SHOW CLUSTER` view and its columns.
- [Cluster errors](Clustering/errors.md) — every code a cluster statement fails with, and what to do.
- [Licensing](licensing.md) — install, read, renew and replace a license, and what happens when it ends.

## Write a client

[Protocol](Protocol/README.md) specifies what a client in another language sends and reads, and [Client conventions](Clients/conventions.md) what every client does the same way. The [conformance kit](Protocol/conformance.md) holds the files a client tests itself against, and the [MQL skill for AI agents](https://github.com/mnemic/agents) teaches an agent to write MQL.

## About Mnemic

- [Editions](editions.md) — what every server does, and what Mnemic Enterprise adds.
- [Compatibility](compatibility.md) — what stays compatible within 1.x, and where Mnemic runs.
- [Limitations](limitations.md) — what Mnemic does not do.
- [Release notes](release-notes/1.0.1.md) — what each release brings.

## Get help

[First program problems](troubleshooting.md#first-program-problems) lists the messages a first program can meet and what fixes each. [Common errors](MqlReference/errors.md) explains each error a statement can fail with. [Support](troubleshooting.md#requesting-support) says what to send when you ask for help, and [Reporting a vulnerability](security.md#reporting-a-vulnerability) says how to report a security problem.
