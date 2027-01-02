# Recover writes a failover lost

Available in: **Mnemic Enterprise**, license capability `cluster`.

List the writes that a failover or a forced start lost, and write them to a script that you can run again.

You need this page if you use [asynchronous commits](replication.md), or after you [started again from one server](break-glass.md#start-again-from-one-server). The leader answers such a write before a majority holds it, so a leader that fails can take the last ones with it. A failover never loses a synchronous write that was confirmed. A forced start can.

When the old leader comes back, it stops with `DIVERGED`, and keeps the writes that the cluster does not have. They stay in the folder `rollback` of its `cluster.data-dir` until you delete them, also after a reinstall.

## Before you start

- Do this before the old leader is emptied or thrown away. A reinstall keeps the files.
- Everything but the last task runs on the server that holds the writes, as `sa`, in a session that stays there ([connect to one server](recovery.md#connect-to-one-server)).
- The cluster needs a leader, since the server asks it how each write ended.

## List the lost writes

```sql
SHOW CLUSTER ROLLBACK WITH SETTLEMENT
```

Each row is one transaction. It shows the `File`, the database, the collections, the time of the commit, and how many rows it inserted, updated and deleted, and never a value ([every column](views.md)).

| Column | What to look for |
|---|---|
| `AsyncLocalCommit` | True: your application was told that the write succeeded, and it is lost. False: the write was synchronous. After a failover it was never confirmed. After a forced start it may have been, and `NotExportableReason` is `ANSWER_UNKNOWN`. |
| `Settlement` | `replaced`: the cluster does not have it. `in-history`: the cluster has it after all. `aborted`: the cluster counts it as not committed. After a forced start the database may hold it all the same, and the script says so. `not-asked`: you left out `WITH SETTLEMENT`. |
| `NotExportableReason` | Null: you can export it. Otherwise why you cannot, as for a damaged file or a change of users. |

## Export them as a script

1. Make a folder for the scripts on that server, outside its own directories:

   ```sh
   install -d \
     -o mnemic \
     -g mnemic \
     -m 0700 \
     /srv/mnemic-exports
   ```

2. Export one file, with its name from the column `File`:

   ```sql
   EXPORT CLUSTER ROLLBACK '30-4.log' TO '/srv/mnemic-exports/lost-30-4.mql'
   ```

   One script is for one database. If the file holds writes to several, the statement fails with [`ROLLBACK_EXPORT_SPANS_DATABASES`](errors.md#rollback_export_spans_databases) and names them. Export each on its own:

   ```sql
   EXPORT CLUSTER ROLLBACK '30-4.log' DATABASE 'shop'
     TO '/srv/mnemic-exports/lost-30-4-shop.mql'
   ```

   To export a single transaction, name its `TransactionId`:

   ```sql
   EXPORT CLUSTER ROLLBACK '30-4.log' TRANSACTION '<transaction id>'
     TO '/srv/mnemic-exports/lost-one.mql'
   ```

3. Read the answer. `Transactions` is how many the script writes again. `NotExportable`, `ValuesWithNoMqlForm` and `Damaged` count what it could not write, which the script holds as comments.

The path must be a full path to a new file in a folder that exists. The server's own directories are refused, and so is a path it cannot write to, with [`ROLLBACK_EXPORT_TARGET_REFUSED`](errors.md#rollback_export_target_refused).

> [!WARNING]
> The script holds your data in plain text. Only the server's user can read it. Keep it as you keep a backup, and delete it when you are done.

## Run the script

> [!WARNING]
> A script run in the wrong database writes its rows into collections of the same names there, as into another customer's. Nothing in the script can stop that. Do steps 2 and 3 every time.

1. Export again right before you run it, and run it at once. A client may have asked in the meantime how its write ended, and have written it again.

2. Read the script. Its first lines name the one database it is for, with its id, and give warnings. Check your application's own records for writes it has repeated. After a forced start, do what it says above each transaction marked `THE DATABASE MAY HOLD IT` before you run it: if your application has deleted the rows since, the script brings them back.

3. On the leader, in a [session that stays there](recovery.md#connect-to-one-server), compare `Database` and `DatabaseId` with the script:

   ```sql
   SHOW CLUSTER DATABASES
   ```

   If the name has another id, the database was dropped and created anew: do not run the script.

4. Copy the script to the same path on the leader's machine, and run it in that database, as root. Always use `-f`, which stops at the first error:

   ```sh
   export MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
   mnemic-shell \
     -d shop \
     -f /srv/mnemic-exports/lost-30-4-shop.mql \
     > run.log
   ```

5. Without an error, every transaction is written. Otherwise go through what failed. Each transaction checks that its rows are as the lost write found them, and writes nothing if they are not.

### A check failed

- **An insert fails** when its key is taken. After a forced start the database may hold the write already. The script marks such a transaction `THE DATABASE MAY HOLD IT`, above its `BEGIN TRANSACTION`, and says how to tell. If the database holds it, go on with the rest as below. If a row is missing, it was never written or was deleted since. Ask the application before you run the transaction, since no check stops it.
- **An update or a delete fails** when the row has changed since. The error has the code `INVALID_VALUE`, and its message holds `ROLLBACK_EXPORT_ROW_CHANGED`.

The error does not name the row of an update or a delete. The failed transaction is the last one that the shell started. Count them in what it printed, here kept in `run.log`, and print that transaction:

```sh
script=/srv/mnemic-exports/lost-30-4-shop.mql
failed=$(grep -c '^Transaction started' run.log)
awk -v failed=$failed \
  '/^BEGIN TRANSACTION;$/ { n++ } n == failed { print; if (/^(COMMIT|ROLLBACK);$/) exit }' \
  $script
```

Compare the row with the lost write below the check. If you still want it, change the row by hand. Do not take the check out and run the rest, since later transactions build on this one.

The transactions before the one that failed are written. To go on after it, write the rest to a script of its own, and run that as in step 4:

```sh
awk -v failed=$failed \
  '/^BEGIN TRANSACTION;$/ { n++ } n == 0 || n > failed' \
  $script > /srv/mnemic-exports/rest.mql
```

A later transaction that builds on the failed one fails its own check. Go on in the same way then, with `rest.mql` as the `script`, and with a new name for each script you write.

## Details

### Uncertain transactions

The leader can tell of most transactions that they are lost. For a very old one it may not know, and then `NotExportableReason` is `SETTLEMENT_UNCERTAIN`. The cluster may hold it already. To export these too:

```sql
EXPORT CLUSTER ROLLBACK '30-4.log' INCLUDING UNCERTAIN
  TO '/srv/mnemic-exports/lost-30-4-all.mql'
```

The script marks each as `UNCERTAIN`. Compare it with the current data, and take out those already there before you run the script.

After a forced start, `NotExportableReason` is `ANSWER_UNKNOWN` for synchronous writes. The servers that could tell how they ended are lost. Your application may have been told that such a write succeeded, that it failed, or nothing. `INCLUDING UNCERTAIN` exports these too, and the script marks each as `ANSWER UNKNOWN`. Ask the application about each. Keep those it was told succeeded, and take out those it was told failed or has written again.

One marked `ANSWERED SINCE` was looked up after the forced start, and the cluster answered that it did not commit. The application may have written it again, so ask it first. Of a write marked `THE DATABASE MAY HOLD IT` the script cannot always tell whether anyone has looked it up, so ask about that one too.

The leader keeps how each transaction ended for one hour by default. The script says when a transaction is older than that. Its client may then have been told that it failed, and have written it again.

### What the script holds

- Each transaction stands between `BEGIN TRANSACTION` and `COMMIT`, with a header, and with one `INSERT` or `DELETE` a row. An update is an `INSERT ... ON CONFLICT DO UPDATE`.
- Rows keep the creation time and user of the lost write.
- A transaction that cannot be exported is a comment with its reason. If a row holds a value that MQL cannot write, or is damaged, the row is a comment and its transaction ends with `ROLLBACK`.
- Creating and dropping databases, users and grants, temporal and sealed rows, and changes to the schema are not exported.

### What the checks do not see

The check compares the row's revision and its creation time. The row must be older than the last commit that this server and the cluster share, which the header gives. When that commit is not known, the header says so, and the row must be at least one minute older than the lost write. A row written within that minute then fails, even if nobody changed it since.

Compare these rows yourself before you run the script:

- Rows inserted again since with an old `CREATEDAT` of their own, as by an import.
- Rows of a database that was restored since.
- Rows deleted after the failover and inserted again by a statement that was already waiting for the new leader.
- A lost insert that your application sent again with the same `CREATEDAT` and another value. A lost update of it would write over the new value.
- Where the last shared commit is not known, rows written while the old leader's clock was more than a minute ahead of the new one's.

### A field added since

If a collection has gained a `NOT NULL` field since the loss, a lost write to it fails and names the field. Add a value for the field to the statement in the script. An update leaves the value the row has.

### Triggers

The script holds also the rows that triggers wrote, and its own statements fire the triggers again. An audit row would then be written twice, or its transaction fails. The header names the collections with triggers. Before you run the script, do one of these:

- Take out the statements for the rows that triggers write, together with the check above each. The triggers write those rows again, with new keys and times.
- While no application writes, drop the triggers, run the script, and create them again.

### Materialized views

The rows of an incremental materialized view are left out, since the server writes them itself. `Views` and `ViewRows` in the answer say which and how many.

If the header says `WARNING: COLLECTIONS`, a collection was renamed or dropped since, and the script would write to whatever has its name now. Look up on the leader what that is first. If the header says that the server could not list its views, take out the statements for the rows of views, which `FROM [Mnemic].[MaterializedViews]` lists. They fail otherwise.

### Files, answers and traces

- An archive is a `.log` file, most with a `.manifest` beside it. Delete the two together.
- `Outcome` is `written`, or `written-durability-unknown` when a crash right then could still lose the file. If you need it, export it again to a new path.
- `REPLICATION_ROLLBACK_EXPORTED` ([1972](replication-events.md#event-1972)) logs who exported what, and never the path. The server masks the path in its lists of running and slow statements.
- A server that fell far behind keeps its own writes when it takes a snapshot, also those the cluster has. That is why you ask with `WITH SETTLEMENT`.

## See also

- [How writes are replicated](replication.md) — synchronous and asynchronous collections, and what a failover can lose.
- [Repair a server that stopped](recovery.md) — reinstall the old leader when you have what you need.
- [Cluster views](views.md) — every column of `SHOW CLUSTER ROLLBACK`.
- [Cluster errors](errors.md) — every code an export fails with.
