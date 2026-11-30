# Embedded databases

Run the database engine inside your own .NET process, on Windows x64, on a file or in memory, with no server.

Embed the engine in an application that keeps its database to itself, such as a test suite, a tool or a desktop application ([embedded databases](../README.md#embedded-databases)). Install the in-process client instead of the remote one:

```shell
dotnet add package Mnemic.Client.InProcess
```

Open a database file with `OpenLocalAsync`, which creates the file when it does not exist:

```csharp
using Mnemic.Client.InProcess;
using Mnemic.Client.Shared.Query;

var path = Path.Combine(AppContext.BaseDirectory, "shop.mnemic");

await using var local = await MnemicDatabaseExtensions.OpenLocalAsync(
    path,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = local.GetCollection<string, Product>("[Shop].[Products]");

await products.UpsertAsync(
    new Product { Sku = "HOM-3001", Name = "Pour-over coffee set", Price = 540m },
    update => update.Set(product => product.Price, 540m));

var count = await products.AsQueryable().CountAsync();
Console.WriteLine($"{count} product in {Path.GetFileName(path)}");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
1 product in shop.mnemic
```

The database is a `MnemicDatabase`, as one opened on a server is. Everything on the other pages works the same on it, except what concerns a connection: it has no TLS, no users or roles, no pool and no server address. Its recovery log lies beside the file. The upsert leaves the one product as it is, so the program prints the same when it runs again.

## Snapshot reads

An embedded engine reads snapshots by default, as a server does: a transaction reads at `SNAPSHOT`, one snapshot pinned at `BEGIN` ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). `EngineOptions.SnapshotIsolation = false` turns it off, and each read then sees what had committed when it ran.

The history a snapshot can still read is held in memory ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). Every engine of the process shares one budget for it, the lower of 2 GiB and a tenth of the memory available to the process, unless `EngineOptions.MaxSnapshotHistoryBytes` gives an engine a budget of its own. A commit that would pass the budget ends the oldest snapshots instead, whose next read fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old).

## One open of a file

A process opens a database file once. The open holds a `.lock` file beside the database until it closes. A second open of the path, in another process or in the same one, fails with [`DATABASE_FILE_IN_USE`](../../troubleshooting.md#an-open-fails-with-database_file_in_use):

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.InProcess;

var path = Path.Combine(AppContext.BaseDirectory, "shop.mnemic");

await using var first = await MnemicDatabaseExtensions.OpenLocalAsync(path, options => { });

try {
    await using var second = await MnemicDatabaseExtensions.OpenLocalAsync(path, options => { });
} catch (MqlException refused) {
    Console.WriteLine($"The second open failed with {refused.Class} / {refused.Code}");
}
```

It prints:

```text
The second open failed with User / DATABASE_FILE_IN_USE
```

An open the engine refuses throws an `MqlException`, as every other refusal of the client does, with its `Class` and `Code` and the engine's exception as its `InnerException`. To work on the database from several places at once, open [sessions](#sessions) on the one open.

## In memory

A path that begins with `:memory:` opens a database that lives in the process's memory, with no file and nothing kept when the process ends. The rest of the path names it: a later open of the same name in the same process opens the same database, and a second open while one holds it fails with `DATABASE_FILE_IN_USE`, as a file's does. So a test suite, for example, gives each test a name of its own:

```csharp
using Mnemic.Client.InProcess;
using Mnemic.Client.Shared.Query;

await using var scratch = await MnemicDatabaseExtensions.OpenLocalAsync(
    ":memory:scratch",
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = scratch.GetCollection<string, Product>("[Shop].[Products]");
await products.InsertAsync(new Product { Sku = "OUT-4002", Name = "Bottle", Price = 320m });

Console.WriteLine($"{await products.AsQueryable().CountAsync()} product in memory");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
1 product in memory
```

Its telemetry names the database by the name after `:memory:`, as it names a file's by the file's name without its extension ([telemetry](telemetry.md#an-embedded-database)).

## Sessions

An embedded database is one session, as a database on a server is, so the statements sent on it run one after another. `OpenSessionAsync` opens another session over the same engine, for work that runs beside the first, with the same registrations. Its statements, transactions and settings are its own:

```csharp
using Mnemic.Client.InProcess;
using Mnemic.Client.Shared.Query;

var path = Path.Combine(AppContext.BaseDirectory, "shop.mnemic");

await using var local = await MnemicDatabaseExtensions.OpenLocalAsync(
    path,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

await using var second = await local.OpenSessionAsync();

var products = second.GetCollection<string, Product>("[Shop].[Products]");
var count = await products.AsQueryable().CountAsync();

Console.WriteLine($"{count} product seen from a second session");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
1 product seen from a second session
```

Disposing a session refuses its later statements, rolls back what it left open once its running statement returns, ends its subscriptions and leaves the engine open. Disposing the database that opened the engine ends its own session and every session still open, then closes the engine, which waits for a statement still running and rolls back what it left open.

A disposal called from inside a statement of a session it would end, such as from a hook that statement dispatched, would wait for itself. So it fails at once with [`TRANSACTION_COMPLETION_INSIDE_OPERATION`](../../MqlReference/errors.md#transaction_completion_inside_operation), whose message says to return from that work first.

## Engine options

`OpenLocalAsync` takes `EngineOptions` instead of a path to set the engine's own options, such as the statement timeout every session of it starts with or a directory its recovery log is archived to ([point-in-time recovery](../../MqlReference/maintenance.md#wal-archiving-and-point-in-time-recovery)). The standalone server sets the same two through `MNEMIC_STATEMENT_TIMEOUT` and `MNEMIC_WAL_ARCHIVE_URI` ([configuration](../../configuration.md#standalone-server-environment)):

```csharp
using Mnemic.Client.InProcess;
using Mnemic.Engine.Configuration;

var options = new EngineOptions {
    FilePath = Path.Combine(AppContext.BaseDirectory, "tuned.mnemic"),
    DefaultStatementTimeout = TimeSpan.FromMinutes(2),
};

await using var tuned = await MnemicDatabaseExtensions.OpenLocalAsync(options, database => { });

Console.WriteLine($"tuned.mnemic is at schema level {tuned.SchemaLevel}");
```

It prints:

```text
tuned.mnemic is at schema level 0
```

Two options decide whether a file opens:

- `PageSize` is the size of the file's pages in bytes: 4096, 8192 or 16384, and 8192 when unset, the size a server uses. Open a file with the page size it was created with, because any other fails with [`HEADER_PAGE_SIZE`](../../troubleshooting.md#an-open-fails-with-header_page_size).
- `AllowUnverifiedDatabaseFileLock` opens a file on a file system that does not enforce file locks, which otherwise fails with [`DATABASE_FILE_LOCK_UNVERIFIED`](../../troubleshooting.md#an-open-fails-with-database_file_lock_unverified). The file then has no protection from a second open, and every open logs a warning.

The overload that takes a path also takes the plugins the engine loads, in the order it loads them.

An application can also change a collection's schema through the engine's own API, outside a migration, with the `Alter…Async` methods of the `IEngineCollection` that `MnemicEngine.GetCollectionAsync` returns, such as `AlterAddFieldAsync`. Such a call throws while an open transaction holds uncommitted writes to the collection: `Cannot ALTER '<collection>': an open transaction holds uncommitted writes to it, …`. Commit or roll back that transaction first, or make the change with `ALTER COLLECTION` in a [migration](../../MqlReference/migrations.md) ([DDL](../../MqlReference/ddl.md)).

## Backups

`CreateBackupAsync` writes a backup of the database to a file while writes go on. `RestoreBackupAsync` verifies a backup and stages it to replace the database the next time it opens ([BACKUP](../../MqlReference/maintenance.md#backup)):

```csharp
using Mnemic.Client.InProcess;

var path = Path.Combine(AppContext.BaseDirectory, "shop.mnemic");
var backup = Path.Combine(AppContext.BaseDirectory, "shop-backup.mnemic");
File.Delete(backup);

await using var local = await MnemicDatabaseExtensions.OpenLocalAsync(path, options => { });

await local.CreateBackupAsync(backup);
await local.RestoreBackupAsync(backup);

Console.WriteLine($"{Path.GetFileName(backup)} is staged to replace the database at its next open");
```

It prints:

```text
shop-backup.mnemic is staged to replace the database at its next open
```

A backup is itself a database file, which `OpenLocalAsync` opens as it is. To keep a backup as it was taken, restore it to a fresh path instead of opening it. The same calls run on a database on a server, where the path names a file on the server's machine and restoring needs the `ServerAdmin` privilege.

For point-in-time recovery, a database whose recovery log is archived ([archive the WAL](#archive-the-wal)) takes `PointInTimeBackupOptions { RequireArchiveCoverage = true }`. `ArchiveWalAsync`, `CreateRestorePointAsync`, `VerifyPointInTimeRestoreAsync`, `RehearsePointInTimeRestoreAsync` and `RestoreBackupAsync` with `PointInTimeRestoreOptions` run the statements [point-in-time recovery](../../MqlReference/maintenance.md#wal-archiving-and-point-in-time-recovery) describes, each returning the row its statement answers.

## Archive the WAL

An embedded engine archives its recovery log when `EngineOptions` names an archive, with the settings the server's variables give each database ([point-in-time recovery](../../wal-archiving-pitr.md)). `WalArchiveUri` takes an absolute URI, such as a folder's `file:` URI, and `ArchiveWalAsync` cuts the archive at once, as `ARCHIVE WAL` does ([WAL archiving](../../MqlReference/maintenance.md#wal-archiving-and-point-in-time-recovery)):

```csharp
using Mnemic.Client.InProcess;
using Mnemic.Engine.Configuration;

var options = new EngineOptions {
    FilePath = Path.Combine(AppContext.BaseDirectory, "archived.mnemic"),
    WalArchiveUri = new Uri(Path.Combine(AppContext.BaseDirectory, "wal-archive")),
    WalArchiveInterval = TimeSpan.FromMinutes(1),
    WalCapacityBytes = 512L * 1024 * 1024,
};

await using var archived = await MnemicDatabaseExtensions.OpenLocalAsync(options, database => { });

var cut = await archived.ArchiveWalAsync();
Console.WriteLine($"Archived through {cut.CoveredThroughUtc:O}");
```

It prints:

```text
Archived through <instant>
```

- `WalArchiveInterval` asks for a cut that often, 1 minute by default. It is no promise of how much a crash loses: that is the age of `CoveredThroughUtc`, which `[Mnemic].[WalArchive]` also shows ([system collections](../../MqlReference/system-collections.md)).
- `WalCapacityBytes` must cover the longest archive failure the application rides out, with a margin. A WAL that reaches its high watermark refuses new writes before the archive could lose any.
- `WalArchiveFailureTimeout`, 5 minutes by default, and `WalArchiveOperationTimeout`, 30 seconds, are options of the embedded engine alone, which the standalone server runs at their defaults. `WalArchiveCompression`, `None`, is the server's `MNEMIC_WAL_ARCHIVE_COMPRESSION` ([configuration](../../configuration.md#standalone-server-environment)).

### Seal the archive and the backups

An application seals the archive with a protector that reads an archive key file, as `MNEMIC_ARCHIVE_KEY_FILE` does on the server ([key files](../../configuration.md#key-files)). This program writes a key file of one random key the first time it runs, and archives a database of its own, since an engine with a protector refuses an archive written without one:

```csharp
using System.Security.Cryptography;
using Mnemic.Client.InProcess;
using Mnemic.Engine.Configuration;
using Mnemic.Engine.Wal.Archive;
using Mnemic.Engine.Wal.Default.Archive;

var keyFile = Path.Combine(AppContext.BaseDirectory, "archive.keys");
if (!File.Exists(keyFile)) {
    var key = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));
    await File.WriteAllTextAsync(keyFile, $"archive-1 {key}\n");
}

using var archiveKeys = await FileWalArchiveKeyProvider.OpenAsync(keyFile);
var protector = new Aes256GcmWalArchiveProtector(archiveKeys, archiveKeys.ActiveKeyId);
var options = new EngineOptions {
    FilePath = Path.Combine(AppContext.BaseDirectory, "sealed.mnemic"),
    WalArchiveUri = new Uri(Path.Combine(AppContext.BaseDirectory, "sealed-archive")),
    PluginExtensionRegistries = new Dictionary<Type, object> {
        [typeof(IWalArchiveProtector)] = protector,
    },
};

await using var sealedLocal = await MnemicDatabaseExtensions.OpenLocalAsync(
    options,
    database => { });

var cut = await sealedLocal.ArchiveWalAsync();
Console.WriteLine($"Sealed with {archiveKeys.ActiveKeyId} through {cut.CoveredThroughUtc:O}");
```

It prints:

```text
Sealed with archive-1 through <instant>
```

The key provider holds the keys in memory and wipes them when it is disposed, so dispose it after the engine that uses it, as the two `using` declarations do.

- The same key seals every backup and plugin snapshot the engine writes, with or without an archive. A backup opens only where its key is listed, and its manifest stays readable without the key.
- An engine with a protector restores only sealed backups, and refuses a bare one, such as a backup taken before the key was given, with [`BACKUP_INVALID`](../../MqlReference/errors.md#backup_invalid). To seal a bare backup, open it as a database on an engine with the protector and back it up there.
- With a protector, archive and point-in-time scratch that would hold segment plaintext is encrypted under a key that never leaves the process, so no plaintext reaches the temporary volume.
- Never put raw key material in engine options, URIs, logs or manifests.
- An engine with a protector reads only archive history its key authenticates. It fails to open over an archive written without one, with [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](../../MqlReference/errors.md#wal_archive_protection_unsupported), and [bring existing data under the archive key](../../wal-archiving-pitr.md#bring-existing-data-under-the-archive-key) gives the steps that seal such a database.

### Capture the tail and advance retention offline

A closed embedded engine publishes its WAL's surviving tail with `DefaultWalOfflineRecovery.CaptureTailAsync`, first with `DryRun = true`, as `--capture-wal-tail` does for the server ([restore during an incident](../../wal-archiving-pitr.md#restore-during-an-incident)). For a database that is not open, `DefaultWalArchiveRetention.PlanAsync` and `ApplyAsync` plan and apply retention as `PLAN` and `APPLY WAL ARCHIVE RETENTION` do ([advance retention safely](../../wal-archiving-pitr.md#advance-retention-safely)).

## Functions of your own

The application that embeds the engine registers scalar functions of its own with `FunctionRegistry.Register`, or replaces a built-in one other than `TRY` and `EXACT_EQUALS`. A registration holds for the whole process and takes effect at the next statement ([functions a plugin or host registers](../../MqlReference/functions.md#functions-a-plugin-or-host-registers)):

```csharp
using Mnemic.Client.InProcess;
using Mnemic.Mql.Evaluation;

FunctionRegistry.Register("GREETING", 1, 1, arguments => arguments[0].IsNull
    ? EvalValue.Null
    : EvalValue.FromString($"Hello, {arguments[0].AsString}"));

var path = Path.Combine(AppContext.BaseDirectory, "functions.mnemic");
await using var local = await MnemicDatabaseExtensions.OpenLocalAsync(path, options => { });

var rows = await local.QueryAsync<Greeting>("""
    FROM SERIES 1 TO 2 [s]
    SELECT GREETING('Ada') AS [Text]
    """);
Console.WriteLine(rows[0].Text);

public sealed class Greeting {
    public string Text { get; set; } = "";
}
```

It prints:

```text
Hello, Ada
```

`Register` takes the function's name, which compares without regard to case, the fewest and the most arguments it takes, and the implementation. A function a host registers declares no argument types and no result type, so its result is a `STRING` and it reads any argument. `[Mnemic].[Functions]` lists it while it is registered.

## See also

- [Embedded databases](../README.md#embedded-databases) in the client index: when to embed the engine.
- [Point-in-time recovery](../../wal-archiving-pitr.md): archiving the recovery log and restoring to an instant.
- [Configuration](../../configuration.md): the engine settings a server applies.
