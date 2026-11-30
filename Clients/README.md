# Clients

Connect your application to a Mnemic server from .NET, TypeScript, Python, Go, Java, Rust or PHP, through the client for its language.

A client sends statements in [MQL](../MqlReference/README.md) and reads their answers. It has no capability beyond the statements it sends, so every feature of the server is open to every client, and to Studio and the shell, which connect the same way.

| Client | Package | What it is for |
|---|---|---|
| [.NET](DotNet/README.md) | `Mnemic.Client.Remote` | Applications on .NET 11: classes mapped to collections, LINQ queries, transactions and change notifications. |
| [TypeScript](TypeScript/README.md) | `@mnemic/client` | Applications on Node.js 22.12 or later, Bun, Deno and Cloudflare Workers: MQL with exact values, a connection pool, transactions that retry, and row types of the application's own, or generated from a database's catalog. |
| [Python](Python/README.md) | `mnemic` | Applications on CPython 3.11 and later, blocking or asyncio: MQL with exact values, connection pools, transactions that retry, and typed models of the application's own, or generated from a database's catalog. |
| [Go](Go/README.md) | `mnemic.io/go` | Programs on Go 1.26 and later: MQL with exact values, context cancellation, a connection pool, transactions that retry, and structs of the program's own, or generated from a database's catalog. |
| [Java](Java/README.md) | `io.mnemic:mnemic-client` | Applications on Java 21 and later, and Kotlin with coroutines: a blocking API made for virtual threads, MQL with exact values, a connection pool, transactions that retry, and records of the application's own, or generated from a database's catalog. |
| [Rust](Rust/README.md) | `mnemic` | Programs on stable Rust 1.88 and later, async on tokio or blocking. MQL with exact values, statements whose values `mql!` makes parameters, a connection pool, transactions that retry, and subscriptions and rows that stream with backpressure. Structs of the program's own, or generated from a database's catalog. |
| [PHP](PHP/README.md) | `mnemic/client` | Applications on PHP 8.3 and later, on 64-bit builds, from a script, an FPM request, a long-running worker or fibers on an event loop. MQL with exact values, a connection pool, transactions that retry, and subscriptions. Classes of the application's own, or generated from a database's catalog. |
| [Studio](../studio.md) | A Windows desktop application, or served by the server to a browser | Working with a database by hand: writing and running queries, reading and editing documents and their versions, changing the schema, drawing diagrams, and administering users and roles. |
| [The shell](../shell.md) | `mnemic-shell`, in the server's container image | Running statements from a terminal, typed by hand or read from a script, and printing their rows as a table, JSON or CSV. |

[Installation](../installation.md#clients) gives each client's install command, and [compatibility](../compatibility.md#client-packages) its registry and runtimes, the protocol version every client speaks and how each package is versioned.

## One sample database for every guide

Every guide's programs run on one `shop` database on the quickstart's server, the [sample database](../MqlReference/sample-database.md), which each guide's README creates. That README's program runs once, and the code generation pages of the TypeScript, Python, Go and Rust guides end with a migration that raises `shop`'s schema level. So before you follow a second guide, [start over](../MqlReference/sample-database.md#start-over): drop `shop`, then run the second guide's README program.

## Connecting to a server

A client connects to one server as one user, and opens one database there. Every user signs in with a password, and the roles granted to the user decide which statements it may run ([users and roles](../MqlReference/auth-admin.md)).

The connection is encrypted with TLS. A server that is given no certificate makes one for itself on its first start, and no authority vouches for it. A client trusts such a certificate by its fingerprint: 64 hexadecimal digits that name the certificate's key, which the server prints in its log at every start. Give the fingerprint in the URL's `?fingerprint=` or in the client's options. The server renews the certificate it made over the same key, so the fingerprint goes on working ([certificate fingerprints](conventions.md#certificate-fingerprints)). A certificate an authority issued needs no fingerprint. A client trusts a public authority's as a browser does, and your own authority's once its system's trust store holds it or its options name it.

Each guide's connecting page shows how its client opens a connection, trusts an authority's certificate or a server's own by its fingerprint, and presents a certificate of its own for mutual TLS: [.NET](DotNet/connecting.md), [TypeScript](TypeScript/connecting.md), [Python](Python/connecting.md), [Go](Go/connecting.md), [Java](Java/connecting.md), [Rust](Rust/connecting.md) and [PHP](PHP/connecting.md). Every client reads the same [connection URLs](conventions.md#connection-urls) and sends the URL's host as the [TLS](conventions.md#tls) server name. The [protocol](../Protocol/README.md) specifies the connection itself, every frame and value byte for byte. A client in another language implements it and tests itself against the [conformance kit](../Protocol/conformance.md).

## What every client does

Every client reads the same connection URLs, starts from the same timeouts and pool sizes, retries the same failures and names its telemetry the same ([defaults](conventions.md#defaults)). [Client conventions](conventions.md) states each of these rules once, for every client and for anyone who writes one.

## Schemas and typed models

An application reads rows into types it writes itself, which its client's model decoder holds every row to ([decoding rows into models](conventions.md#decoding-rows-into-models)). Each guide's *Your own types* shows how: [.NET](DotNet/types.md), [TypeScript](TypeScript/types.md), [Python](Python/types.md), [Go](Go/types.md), [Java](Java/types.md), [Rust](Rust/types.md) and [PHP](PHP/types.md). For an application that would rather not write them, every client but .NET has a code generator, which writes the same types from the database's catalog: [TypeScript](TypeScript/codegen.md), [Python](Python/codegen.md), [Go](Go/codegen.md), [Java](Java/codegen.md), [Rust](Rust/codegen.md) and [PHP](PHP/codegen.md).

The schema is MQL's either way: the [migrations](../MqlReference/migrations.md) an application runs through any client define it, and the types describe its rows. The .NET client's classes are the application's own types too, and .NET is the one client that can also create a collection from a class. Opening a database creates the collection of each class it registers when none exists, and checks every one that does against its class ([new and existing collections](DotNet/types.md#new-and-existing-collections)).

## Embedded databases

The .NET client can also run the database engine inside the application's own process, on Windows x64, on a database file that process opens, with no server. That suits a test suite, a command-line tool or a desktop application that keeps its data to itself. The database then belongs to that one process: other processes and hosts cannot reach it, and the server's users, roles and TLS play no part. [Embedded databases](DotNet/embedded.md) shows how to open one, and everything else in the .NET pages works the same on either.
