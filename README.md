# Mnemic documentation

Keep your application's documents in typed collections, read those that keep their history as they were at any instant, and get notified when they change.

Mnemic is a document database server, and MQL is the one language that every client, tool and administrator speaks to it. Clients exist for .NET, TypeScript, Python, Go, Java, Rust and PHP, and a .NET application can also run the database engine in its own process. New to Mnemic? Start with the [quickstart](quickstart.md), continue in your language's guide, then take [a tour of MQL](MqlReference/tour.md).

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

## Embed the engine in .NET

[Embedded databases](Clients/DotNet/embedded.md) shows how a .NET application on Windows x64 keeps its database in its own process, and [Configuration](configuration.md#embedded-engine) lists the embedded engine's options.

## Write a client

[Protocol](Protocol/README.md) specifies what a client in another language sends and reads, and [Client conventions](Clients/conventions.md) what every client does the same way. The [conformance kit](Protocol/conformance.md) holds the files a client tests itself against, and the [MQL skill for AI agents](https://github.com/mnemic/agents) teaches an agent to write MQL.

## About Mnemic

- [Compatibility](compatibility.md) — what stays compatible within 1.x, and where Mnemic runs.
- [Limitations](limitations.md) — what Mnemic does not do.
- [Release notes](release-notes/1.0.0.md) — what each release brings.

## Get help

[First program problems](troubleshooting.md#first-program-problems) lists the messages a first program can meet and what fixes each. [Common errors](MqlReference/errors.md) explains each error a statement can fail with. [Support](troubleshooting.md#requesting-support) says what to send when you ask for help, and [Reporting a vulnerability](security.md#reporting-a-vulnerability) says how to report a security problem.
