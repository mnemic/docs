# Compatibility

Check what Mnemic 1.x runs on, which client packages speak to it, and what every later 1.x release keeps working.

## Platforms

- The server runs on Linux, in its [container image](installation.md#server-container), for `linux/amd64` and `linux/arm64`.
- Applications connect through a client in .NET, TypeScript, Python, Go, Java, Rust or PHP, on the runtimes [client packages](#client-packages) lists.
- Studio's desktop application runs on Windows x64.

## Compatibility within 1.x

An upgrade within 1.x keeps your data and your clients working. Every 1.x release:

- opens the data directory any earlier 1.x release wrote, with the backups and the WAL archive it took, and answers from them as that release did;
- keeps each database's catalog, rows, indexes, temporal history and migration history, the master database's users, grants and audit chain, and the server's certificate, whose fingerprint stays the same;
- serves the clients of every earlier 1.x release;
- gives a statement an earlier 1.x release accepted the same meaning and the same answer: the same rows, the same columns by name and type, and the same error code for a refusal;
- adds statements, clauses, functions, options and system collections, but no column or field to an answer an earlier release gave, so a client's typed rows keep decoding.

What an answer reports about the engine rather than your data, such as a plan, a measurement or an identifier the server generated, keeps its columns and not its values. An error's message is for people and may be reworded. A fix may refuse what a defect accepted, or correct what a defect answered, and the release notes of the release that makes it name it.

Going back to an earlier 1.x release is supported by restoring the backup taken before the upgrade, because a later release may write data an earlier one refuses to read ([roll back](upgrade.md#roll-back)). While the data directory's write format ceiling is held at a level the earlier release writes, starting that release goes back too ([keep going back possible](upgrade.md#keep-going-back-possible)). A new major may change any of this, and its release notes give the upgrade path.

Plugins are outside the promise. The plugin API keeps a version of its own, and a server refuses a plugin written against another ([clients, servers and plugins](#clients-servers-and-plugins)).

## Client packages

Every client speaks protocol version `1`, the version Mnemic 1.x speaks ([clients, servers and plugins](#clients-servers-and-plugins)):

| Client | Package | Registry | Runtimes | Protocol |
|---|---|---|---|---|
| [.NET](Clients/DotNet/README.md) | `Mnemic.Client.Remote` | NuGet | .NET 11 | `1` |
| [TypeScript](Clients/TypeScript/README.md) | `@mnemic/client` | npm and JSR | Node.js 22.12 or later, Bun, Deno and Cloudflare Workers | `1` |
| [Python](Clients/Python/README.md) | `mnemic` | PyPI | CPython 3.11 or later | `1` |
| [Go](Clients/Go/README.md) | `mnemic.io/go` | The Go module proxy | Go 1.26 or later | `1` |
| [Java](Clients/Java/README.md) | `io.mnemic:mnemic-client` | Maven Central | Java 21 or later, and Kotlin through `io.mnemic:mnemic-client-kotlin`, built with Kotlin 2.4 and kotlinx.coroutines 1.11 | `1` |
| [Rust](Clients/Rust/README.md) | `mnemic` | crates.io | Rust 1.88 or later | `1` |
| [PHP](Clients/PHP/README.md) | `mnemic/client` | Packagist | PHP 8.3 or later, 64-bit | `1` |

The .NET packages carry the version of the Mnemic release they come with. Every other package is released on its own, with a version of its own. Its major is the major of the Mnemic release whose protocol it speaks, 1 for Mnemic 1. Its minor and patch are its own, a feature raising the minor and a fix the patch, so its API does not break within a Mnemic major. The packages beside a client, such as its OpenTelemetry module or its code generator, are versioned by the same rule.

The .NET client's interfaces, such as `IMnemicClient` and `IMnemicTransaction`, are Mnemic's to implement, and a minor release may add members to them. A decorator or a test double of one in your application implements a new member when you build it against a later package.

## One version for each format and protocol

Each format and protocol Mnemic owns carries a version of its own. Mnemic 1.0 reads and writes version `1` of each:

- the wire protocol and the plugin API;
- the database file and its storage layout, the WAL and its archive, backups, and storage encryption;
- the catalog, vector-index data and the migration history;
- authentication records, audit chains, and Studio's settings.

The versions are independent, so one boundary can change without the others.

A 1.x release that changes a format writes it under a new version of that format's own marker, and keeps reading every version an earlier 1.x release wrote. The wire protocol stays at version `1` for all of 1.x.

The database file and the WAL also have a version `2`, which records the commit origin position a plugin that takes part in a database's commits needs. Only such a database is written in it. It begins at the open where that plugin first registers, or with the first change a plugin offers it from another database, even one the database then refuses.

From then on the database's file header is version `2`, in both of its copies. The backup and WAL archive formats themselves stay at version `1`. A database at version `2` stays there, also when it is opened without the plugin.

Every other database keeps version `1` in its file header. Unless the write format ceiling is held at level `1`, the WAL of every database is written at version `4`, and its catalog keeps the row counts, which 1.0 refuses with `CATALOG_METADATA_CORRUPT`.

1.0.0 and 1.0.1 read only version `1`. They refuse a database whose header is version `2` with `HEADER_FORMAT_VERSION`, before they write anything:

```text generated
Cannot open database: format version 2 is unsupported; exact version 1 is required. Recreate the database.
```

To go back to one of them, restore a backup taken before the plugin first registered ([roll back](upgrade.md#roll-back)). For a plugin that only applies changes from another database, take one from before it first offered the database a change.

While the write format ceiling is held at level `1`, neither the registration nor the change is accepted, and the database stays at version `1` ([format levels](#format-levels)).

Vector-index data has a version `2` as well, which finds near rows better where rows lie in groups far apart. The server reads both versions. An index of version `1` answers as it did, and the server builds it again in version `2` in the background, at the first open or once the write format ceiling rises to level `2`. While the ceiling is held at level `1`, vector indexes are written in version `1`, and one of version `2` that a restored backup brought is built again in version `1` ([memory and recovery](MqlReference/vectors.md#memory-and-recovery)).

A file, a record or a message of a version no 1.x release wrote is refused rather than interpreted, and so is one whose version is missing or malformed. Mnemic never guesses at bytes another layout wrote, since reading them as its own could produce a database that looks right and is not.

## Format levels

A format level names the formats a release may write. Level `1` holds every format 1.0 writes, version `1` of each. Level `2` adds version `2` of the database file and of vector-index data, versions `2` to `4` of the WAL, and the row counts a database keeps in its catalog. It also adds the portable state cut a plugin writes, a role that carries a server permission, and two records: the plugins a data directory requires, and the mark of a staged snapshot as another host's. A release reads every level of its major up to its newest, and writes no level above its data directory's write format ceiling ([the write format ceiling](operations.md#the-write-format-ceiling)).

While the ceiling is held at level `1`, the server writes only what 1.0 reads: every database, backup, WAL and WAL archive keeps version `1`, and every statement 1.0 accepted keeps its answer. What would write level `2` is refused with [`FORMAT_LEVEL_NOT_RAISED`](MqlReference/errors.md#format_level_not_raised) before anything is written:

- opening a database whose file is version `2`;
- restoring a backup or a plugin's snapshot of one, or a point-in-time restore or rehearsal whose replay would make one, refused before the restore is staged, which removes the copy it read;
- what a plugin does that needs level `2`: taking part in a database's commits, applying a change from another database, writing or installing a portable state cut, installing another host's snapshot, and recording that the data directory requires the plugin.

A `CREATE ROLE` or `ALTER ROLE` after which a role carries a server permission is refused the same way ([roles and permissions](MqlReference/auth-admin.md#roles-and-permissions)). Releasing a requirement the data directory records is always accepted. A plugin that needs level `2` works once the ceiling is raised to it.

## Clients, servers and plugins

A client and a server both speak protocol version `1`. Every field and operation of the protocol is mandatory, and a connection does not negotiate versions: a server answers a client of another protocol version with [`PROTOCOL_VERSION_UNSUPPORTED`](MqlReference/errors.md#protocol_version_unsupported) ([protocol version](Protocol/connection.md#protocol-version)).

What a release adds reaches only a client that asks for it, so a client of an earlier 1.x release keeps reading the answers it was written for. A client asks in its `Connect` for an answer that is new since 1.0 ([features](Protocol/connection.md#features)). A server of 1.0 refuses that `Connect`, and the client sends it again as a client of 1.0 sends it.

A client that gives session parameters when it connects sends them in a `ConnectWithSessionParameters`, which a server of 1.0 answers with [`UNKNOWN_OPCODE`](MqlReference/errors.md#unknown_opcode) ([servers without ConnectWithSessionParameters](Protocol/connection.md#servers-without-connectwithsessionparameters)). The client then connects without them when every one is optional, and otherwise fails, so give a required parameter, such as a connection URL's `set.` parameter, only to servers of this release or later.

A statement can be stopped as the database drains its statements: at a migration's start, at a close of the database, or at a reopen of the server's own database. It answers the retryable [`STATEMENT_DRAINED`](MqlReference/errors.md#statement_drained) to a client that asks for it, as the .NET client does, and to every embedded session. A client of 1.0 reads [`CANCELLED`](MqlReference/errors.md#cancelled) for it, as 1.0 answered it.

An embedded session reads `STATEMENT_DRAINED` without asking, because an application that embeds the engine runs the engine of the release it was built with. This is a change from 1.0 for such an application. The result, and an `MqlException` built from it, read the class `Transient` and the code `STATEMENT_DRAINED` where 1.0 gave `Cancellation` and `CANCELLED`, so a transaction function reruns the statement.

A server plugin can end a session gracefully, for a reason of its own. A client that asks for it reads the end as a `SessionEnded` frame with the retryable [`SESSION_ENDED`](MqlReference/errors.md#session_ended) and the plugin's reason. A client of 1.0 reads the `SessionTerminated` frame it knows, with [`SESSION_TERMINATED`](MqlReference/errors.md#session_terminated) and the reason in its message.

A transaction the server rolled back because its database became fenced fails each later statement with the class and code its `COMMIT` fails with, to a client that asks for it, as the .NET client does. A client of 1.0 reads [`TX_ABORTED`](MqlReference/errors.md#tx_aborted) for those statements, as 1.0 answered them.

A server plugin can set values on each statement's answer. A client that asks for them reads them in a `StatementAnnotations` frame right before the answer's end ([StatementAnnotations](Protocol/requests.md#statementannotations)). A client of 1.0 reads its answers without them.

A plugin declares API version `1` and implements the whole plugin interface. The server loads no plugin written against another version. A plugin also needs a server of the release it was built for or a later one. A server refuses a plugin built for a later release before it opens any database, and names the plugin's file, the assembly and both versions. It refuses a plugin of either kind with exit code `2`, the configuration status ([check a configuration](configuration.md#check-a-configuration)).

## Studio

Studio's desktop application has the version of the Mnemic release it comes from ([get Studio](studio.md#get-studio)). Any 1.x desktop application works with any Mnemic 1.x server, since both speak protocol `1` and Studio reaches the server through MQL, as every client does. Upgrade either one without the other. The Studio a server serves connects to that server and no other, so it always has the server's version.

## Versions that are not Mnemic's

These are not format versions: TLS 1.2 and 1.3, the versions of the client packages and the container image, and the versions an extension gives its own payloads. Neither are the counters Mnemic keeps: commit sequence numbers, log positions, temporal revisions, key generations and archive generations. Nor are the schema and migration levels of your own database, which your application owns ([migrations](MqlReference/migrations.md)).

A user's password hash is strengthened to the current work factor when the user next signs in. That is security maintenance inside version `1` of the authentication record, not a change of format.

## See also

- [Upgrade](upgrade.md)
- [Installation](installation.md#server-container)
- [Clients](Clients/README.md)
- [Release notes for 1.0.0](release-notes/1.0.0.md)
- [Release notes for 1.0.1](release-notes/1.0.1.md)
