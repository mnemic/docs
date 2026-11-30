# Limitations

Check what Mnemic does not do before you build on it: its boundaries in deployment, schema, queries, triggers, views and identity.

Query-specific syntax and workarounds remain authoritative in the [MQL reference](MqlReference/README.md).

## Deployment

- One engine/server owns one writable database file. Built-in replication, high availability, sharding, and multi-writer clustering are absent.
- The production target is a trusted single-node deployment, not hostile multi-tenant isolation within one server process.
- Tier-1 targets are the server on Linux, in its container image for `linux/amd64` and `linux/arm64`, and embedded databases and Studio's desktop application on Windows x64, on .NET 11. Each client runs on the runtimes [compatibility](compatibility.md#client-packages) lists for it.
- The standalone server, which the container image runs, resolves only the settings in [configuration](configuration.md#standalone-server-environment). It opens every database with the default engine options apart from what those settings set, plus the plugins it loads ([what the server leaves at its defaults](configuration.md#what-the-server-leaves-at-its-defaults)).
- An engine option no server setting covers, such as the in-memory streaming limit, keeps its default on the server. Only an embedded application sets it, because the types a [programmatic server host](configuration.md#programmatic-server-host) would set it through are not distributed.
- Storage encryption is opt-in: `MNEMIC_STORAGE_KEY_FILE` on the standalone server, `EncryptionKey` or `EncryptionKeyProvider` on an engine an application hosts. It protects durable pages, WAL, backups, plugin snapshots, and temporary spill. Operators supply and retain the keys. A database is encrypted only from its creation: an existing plaintext database cannot be encrypted, in place or by restoring its backup into an encrypted server ([data at rest](security.md#data-at-rest)).
- Database-page compression is absent. Application payload compression remains an application concern.
- The built-in WAL archive provider accepts durable absolute `file:` destinations.
- On every host, an encrypted database cannot archive its WAL, so point-in-time recovery needs a plaintext database. A WAL archive (`MNEMIC_WAL_ARCHIVE_URI`, `WalArchiveUri`) is refused beside storage encryption (`MNEMIC_STORAGE_KEY_FILE`, `EncryptionKey`), because the archive does not use the keyed WAL framing an encrypted database writes. Sealing the archive and the backups under an archive key (`MNEMIC_ARCHIVE_KEY_FILE`) does not lift this.
- The standalone server seals only what a data directory writes from its first start with the archive key, and it cannot bring an archive or backups written without the key under it ([seal the archive](wal-archiving-pitr.md#seal-the-archive-from-the-first-start)).

## Schema and storage

- Primary keys are single-field `INT8`, `INT16`, `INT32`, `INT64`, `GUID`, `STRING`, or `BYTES`. Composite primary keys are absent.
- Encoded keys must fit the B+ tree key bound. Oversized variable keys fail before mutation.
- `AUTOINCREMENT` applies to `INT32` and `INT64`, and `SEQUENTIAL` applies to `GUID`.
- References of every shape (scalar, packed array, inside array objects, and pinned) support all seven primary-key types. Pinned references require a temporal target and cannot `Cascade`. An unpinned packed reference array rejects `SetNull`, and `Cascade` removes its individual references instead.
- Logical dump/import is absent. Backup/restore is physical and format-bound.
- Full-text and spatial indexes are absent. Secondary B+ tree indexes support compound keys, covering fields, and deterministic partial predicates. Vector search supports exact top-k and the optional Vamana approximate index provider.

## Queries

- Prepared-statement handles and wire compression are absent. A connection can carry multiple outstanding requests with correlated responses, control frames, and notifications. Ordinary statements execute in order through result delivery. See [request cancellation](MqlReference/cancellation.md) for queue bounds.

## Triggers

- Triggers are `BEFORE` or `AFTER` and per-row. They support combined events, ordered statement lists, and an optional `WHEN` condition.
- `NEW`/`OLD` are read-only and exposed only for the event combinations in the [trigger reference](MqlReference/triggers.md).
- Writable `NEW`, statement-level triggers, transition tables, and deferred trigger execution are absent.

## Views

- Ordinary and materialized views are read-only to user DML.
- Complex incremental views use transaction-owned full recomputation for joins, windows, subqueries, temporal shapes and grouping outside the per-group class. A view grouped by its key field recomputes a touched group, rather than changing it in place, when its own columns cannot decide the change.
- Materialized views use an explicit single-field primary key.

## Server and identity

- Authentication is built in, and federated identity providers are absent.
- Authorization is granted per database: per-collection grants, row-level security, and column masking are absent ([users and roles](MqlReference/auth-admin.md)).
- Automatic TLS manages a persistent self-signed certificate. Public-CA automation such as ACME is external to Mnemic, and the server reads a certificate of your own only when it starts ([use a certificate of your own](installation.md#use-a-certificate-of-your-own)).
- Plugins are trusted in-process extensions, not sandboxed workloads.

## See also

- [Compatibility](compatibility.md)
- [Configuration](configuration.md)
- [Security](security.md)
- [MQL reference](MqlReference/README.md)
