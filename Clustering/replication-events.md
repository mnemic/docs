# Replication events

Available in: **Mnemic Enterprise**, license capability `cluster`.

Look up an event of a database's replication in the log, and read what to do about it.

The entries look as those of the [cluster events](events.md), with a name in brackets and a number after `event=`, such as `[REPLICATION_TIMED_OUT] event=1901`. Neither ever changes. Search this page for either, or link to an entry by its number, as in `replication-events.md#event-1901`.

## At a glance

| Number | What it is about |
|---|---|
| 1900 to 1951 | [Commits, databases and sessions](#commits-databases-and-sessions-1900-to-1951) |
| 1960 to 1968 | [Index builds](#index-builds-1960-to-1968) |
| 1969 to 1977 | [Changes behind, lost writes and restores](#changes-behind-lost-writes-and-restores-1969-to-1977) |
| 1980 to 1992 | [The check that compares the servers](#the-check-that-compares-the-servers-1980-to-1992) |

Events 1500 to 1799 are on the page [Cluster events](events.md).

"This server" is the one whose log holds the entry. A server that halted applies nothing more until it is mended, and the cluster goes on without it. [Recovery](recovery.md) lists the codes of a halt.

No entry holds a row, a value or the text of a statement. An entry that comes often is logged at most once a minute, with how many it stands for.

## Commits, databases and sessions (1900 to 1951)

| Event | Level | What happened | What to do |
|---|---|---|---|
| <a id="event-1900"></a>1900 `REPLICATION_TERM_OPENED` | Information | A new leader is ready to decide commits. Until this entry, every commit was refused with `REPLICATION_UNAVAILABLE`. The entry says how many transactions of earlier leaders it ended. | Nothing. |
| <a id="event-1901"></a>1901 `REPLICATION_TIMED_OUT` | Warning | Commits were refused with `REPLICATION_TIMEOUT`, because no majority had them in time. None of them takes effect, and the application can run them again. | If it repeats, look for a slow or missing server (1707) and at the disks. |
| <a id="event-1902"></a>1902 `REPLICATION_COMMIT_OUTCOME_UNKNOWN` | Error | A commit got no answer in time, and it is not known whether it took effect. The database takes no commits until it is opened again, which the server does by itself (1903). | Look for a leader that lost its majority. `SHOW CLUSTER TRANSACTION` tells how the transaction ended. |
| <a id="event-1903"></a>1903 `REPLICATION_DATABASE_RECOVERING` | Warning | The server closes a database and opens it again, because its commits stopped, as after a failed write to disk, or because it ran out of memory at a change or while it built a vector index. The sessions on it end. Its commits are refused with `REPLICATION_UNAVAILABLE` until 1904. The other databases go on. | Nothing at first. If it repeats, check the disk of that database, and whether it is full. If the entry says that memory ran out, the server tries again after a pause, up to ten times at one change. [Give it more memory](replication.md#large-transactions) if this repeats. Meanwhile `SHOW CLUSTER STATUS` and `SHOW CLUSTER HEALTH` stay healthy: look at `/health/replication`, or at `Recovering` in [`SHOW CLUSTER DATABASES`](views.md#show-cluster-databases) on that server. |
| <a id="event-1904"></a>1904 `REPLICATION_DATABASE_RECOVERED` | Information | That database is ready again. The entry says how long it took. | Nothing. |
| <a id="event-1905"></a>1905 `REPLICATION_CHANGE_SET_DIVERGED` | Critical | A change does not fit this server's copy of the database, so the copy differs from the leader's. The server halted with `CHANGESET_DIVERGED`. | Restart the server. If it halts again at the same change and the others did not, reinstall it ([recovery](recovery.md)). If the entry speaks of a snapshot, first check that every server runs the same plugins. |
| <a id="event-1906"></a>1906 `REPLICATION_HOST_OPERATION_APPLIED` | Information | This server created or dropped a database, as the cluster did. | Nothing. |
| <a id="event-1907"></a>1907 `REPLICATION_APPLY_RETRYING` | Warning, Error | A database has not taken a change for 10 seconds (Warning), or for 60 seconds and every ten minutes after (Error). Often a session holds the rows. Later changes of that database wait. | At Error, look for a session with a long open transaction on this server, and end it. |
| <a id="event-1908"></a>1908 `REPLICATION_MODE_CHANGED` | Information | A collection was made synchronous or asynchronous, or follows the cluster's default again. | Nothing. |
| <a id="event-1909"></a>1909 `REPLICATION_DATABASE_SNAPSHOT_WRITTEN` | Debug | A snapshot wrote its copy of a database. | Nothing. |
| <a id="event-1910"></a>1910 `REPLICATION_SNAPSHOT_INSTALLED_DATABASES` | Information | The server installed a snapshot of the databases, as when it joined or was far behind. The entry names each database, and those it created and dropped. Reads were refused with `REPLICATION_UNAVAILABLE` meanwhile. | Nothing. |
| <a id="event-1911"></a>1911 `REPLICATION_COMMITS_DRAINED` | Information, Warning | The leader let its commits end before it handed the leadership over or stopped. At Warning the time ran out, and some commits were refused or have an unknown outcome. | At Warning, check that the servers were in contact. The applications get an error, and can ask how the commit ended. |
| <a id="event-1913"></a>1913 `REPLICATION_APPLY_STALLED` | Warning, Error | A database has waited 10 seconds (Warning) or 60 seconds (Error) for one change to be applied or written to disk, or for memory to take the change in. Or a restore has waited as long for its database to be created or opened on this server. Its later changes wait. | Check the disk of this server, and its load. If the event names memory, the server tries again by itself. If it comes often, give the server more memory. |
| <a id="event-1914"></a>1914 `REPLICATION_BUSY` | Warning | Commits were refused with `REPLICATION_BUSY`, because more was written than the cluster can replicate. The entry gives the limit that was reached. | Spread the load over time. If it lasts, look for a slow disk or network, or raise the limit it names ([settings](settings.md)). |
| <a id="event-1916"></a>1916 `REPLICATION_DATABASE_REGRESSED` | Critical | A database is older than it was when this server last ran, as after an old copy of its files was put back. The server halted with `DATABASE_CHANGED_OUTSIDE_CLUSTER`. | Nothing. The server reinstalls itself from the leader ([directories](directories.md)), and waits without another event while there is none. The only server with data has no other to take it from: put back the files it last ran with, or [go on from what it has](directories.md#this-server-holds-the-only-copy). Restore a backup only with `RESTORE DATABASE` on the leader ([backups](backups.md)). |
| <a id="event-1917"></a>1917 `REPLICATION_UNKNOWN_DATABASE` | Critical | A change belongs to a database this server does not have. The server halted with `UNKNOWN_DATABASE`. | [Remove the server and add it anew](recovery.md#remove-a-server-and-add-it-anew). |
| <a id="event-1918"></a>1918 `REPLICATION_JOIN_REFUSED_LOCAL_DATABASES` | Error | The start was refused, because the server has databases of its own and would join a cluster. Joining would replace them. The entry names them. | Move the databases away, or allow it with `cluster.join.discard-local-databases` if you do not need them ([setup](setup.md)). |
| <a id="event-1919"></a>1919 `REPLICATION_SEED_SNAPSHOT_TAKEN` | Information | The first server of a cluster took the snapshot that every new server installs first. | Nothing. |
| <a id="event-1920"></a>1920 `REPLICATION_DATABASE_READY` | Information | A database takes commits again on this server. | Nothing. |
| <a id="event-1921"></a>1921 `REPLICATION_INSTALL_REFUSED` | Critical | The server cannot install the snapshot it received, and halted. `INSTALL_KEY_REFUSED`: a key differs from the other servers'. `INSTALL_NEEDS_WIPE`: its own database is ahead of the snapshot. `FORMAT_CEILING_BELOW_CUT`: it is held at an older data format. | For the first, add the keys of the other servers to the file of the setting it names, below those it has, and restart it. Take none away. For the others, see [recovery](recovery.md). |
| <a id="event-1922"></a>1922 `REPLICATION_OPERATION_NOT_REPLICATED` | Warning | A statement was refused with `CLUSTER_OPERATION_NOT_REPLICATED`, because it would change this server alone, such as creating a database from files already in place. | Use a statement that the cluster replicates ([statements](statements.md)). |
| <a id="event-1923"></a>1923 `REPLICATION_PLUGIN_STATE_NOT_REPLICATED` | Information, Warning | A plugin keeps data on this server alone. At Information it is meant so, as for the audit log. At Warning the plugin does not say, or the plugin is gone. | At Warning, expect that data to be missing after a failover. `SHOW CLUSTER STATUS` lists the collections. |
| <a id="event-1924"></a>1924 `REPLICATION_PORTABLE_STATE_REFUSED` | Critical | A plugin refused a change that the cluster made to users, grants or its own data, and the server halted with `PORTABLE_STATE_REFUSED`. The entry names the plugin and the code. | Restart the server. If it halts at the same change and the others did not, reinstall it ([recovery](recovery.md)). |
| <a id="event-1925"></a>1925 `REPLICATION_COMMIT_WINDOW_TOO_SHORT` | Error, Information | At Error, a database allows its commits less time than the cluster needs, so all of them are refused with `REPLICATION_UNAVAILABLE`. The entry gives the three times that do not fit. At Information, they fit again. | If you changed `cluster.replication.commit-timeout` or `cluster.timing.election-timeout`, set the old value again. If this server was started with a shorter `MNEMIC_COMMIT_PARTICIPANT_DEADLINE`, give it the value of the others and restart it ([settings](settings.md#a-longer-commit-timeout-or-election-timeout)). |
| <a id="event-1926"></a>1926 `REPLICATION_MASTER_STATE_INSTALLED` | Information | The server took over the cluster's users, roles and grants with a snapshot. | Nothing. |
| <a id="event-1927"></a>1927 `REPLICATION_CONFIGURED_ROOT_PASSWORD_IGNORED` | Warning | A server that joined has the cluster's users now. The root user signs in with the cluster's root password, and `MNEMIC_ROOT_PASSWORD` of this server is ignored. | Nothing. To change the password, run `ALTER USER [sa]` on the leader. |
| <a id="event-1929"></a>1929 `REPLICATION_TRANSACTIONS_FENCED_AT_LEADERSHIP_CHANGE` | Information | The leadership moved, and open transactions and migrations on the old leader ended. Their next statement fails with `LEADERSHIP_CHANGED`. The entry says how many. | Nothing. The applications begin again on the new leader. Many of these mean that the leadership moves too often. |
| <a id="event-1930"></a>1930 `REPLICATION_MASTER_POSITIONS_REBASED` | Warning | A reinstallation adjusted how the server counts the changes of its own database. | Nothing. |
| <a id="event-1931"></a>1931 `REPLICATION_LOCAL_STATE_REPLACED` | Warning | A reinstallation replaced the data of this server. The entry names each database, and what this server alone had and the cluster did not. | Look at the kept copy if something is missing ([recovery](recovery.md)). |
| <a id="event-1932"></a>1932 `REPLICATION_TERM_NOT_OPENED` | Error | This server leads and has refused every commit for 10 seconds, because it is not ready to decide them. The entry says why. | If it lasts, move the leadership to another server, or restart this one ([members](members.md)). |
| <a id="event-1934"></a>1934 `REPLICATION_FENCE_FAILED` | Error | A database did not take the role the server gave it. It may accept statements on a server that does not lead, but every commit is refused. The server tries again at once. | If it repeats, restart the server and report it with the log. |
| <a id="event-1935"></a>1935 `REPLICATION_READS_REFUSED` | Warning | Reads were refused on this server. The entry gives the database, and how many for each code. Logged at most once a minute. | For many `NO_LEADER` or `STALE_READ`, check the connection between this server and the leader. |
| <a id="event-1936"></a>1936 `REPLICATION_TRANSACTION_SETTLED` | Warning | Commits were refused with `TRANSACTION_SETTLED`. Somebody had asked with `SHOW CLUSTER TRANSACTION` how the transaction ended before its commit arrived, and it was settled as not committed. | Nothing. The application can run the work again. |
| <a id="event-1937"></a>1937 `REPLICATION_OUTCOMES_OVER_CAP` | Warning | The server remembers more ended transactions than `cluster.replication.outcome-cap`, because it never forgets one that is too young. | Raise `cluster.replication.outcome-cap` ([settings](settings.md)). |
| <a id="event-1938"></a>1938 `REPLICATION_PARTS_HELD_FOR_SNAPSHOT` | Information | Large transactions have kept the leader from taking a snapshot for 10 seconds. New large ones wait until it has one, at most for the commit timeout. | If it repeats, divide the large transactions into smaller ones. Otherwise the log grows. |
| <a id="event-1939"></a>1939 `REPLICATION_PORTABLE_WRITE_RUN_FOR_MEMBER` | Information | The leader made a change for another server, such as a new root password set on a follower. The entry names that server, the change and how it ended. | Make sure that it was meant. |
| <a id="event-1940"></a>1940 `REPLICATION_PORTABLE_WRITE_STALLED` | Warning, Information | At Warning, such a change has waited 30 seconds for the leader. It is sent again. At Information, the entry says how it ended. | Check that this server reaches a leader. For a root password, see [break-glass](break-glass.md). |
| <a id="event-1941"></a>1941 `REPLICATION_DATABASE_CHANGED_OUTSIDE_CLUSTER` | Critical | The files of a database were replaced while this server did not run. The server halted with `DATABASE_CHANGED_OUTSIDE_CLUSTER`, detail `FILES_REPLACED`. | Nothing. The server reinstalls itself from the leader ([directories](directories.md)), and waits without another event while there is none. The only server with data has no other to take it from: put back the files it last ran with, or [go on from what it has](directories.md#this-server-holds-the-only-copy). Find out who replaced the files. |
| <a id="event-1942"></a>1942 `REPLICATION_SESSIONS_ENDED_FOR_LEADER_CHANGE` | Information | The server ended sessions after the leadership moved, so that their clients connect to the new leader. The entry gives the reason ([below](#reasons-of-event-1942)) and how many. | Nothing. |
| <a id="event-1943"></a>1943 `REPLICATION_LEADER_WAIT_EXPIRED` | Warning | A client waited for a leader, for up to four election timeouts, and none took it. The entry says what waited and what it was answered. | Nothing during a restart or an election. Otherwise the server reaches no leader, or the majority is lost: see `SHOW CLUSTER STATUS`. |
| <a id="event-1944"></a>1944 `REPLICATION_SESSION_LEDGER_FULL` | Warning | More than 65,536 open sessions, more than the server can follow, have connected to it directly. It ends the least active ones when the leadership moves next. Sessions that came through another server do not count. | Let the applications share their connections in a pool, or send their reads to the other servers ([read from followers](follower-reads.md)). More addresses in the URL do not help, since every write goes to the leader. |
| <a id="event-1945"></a>1945 `REPLICATION_BATCH_APPLY_DISAGREED` | Error | A database refused several changes at once and took each of them alone. Nothing is lost. It applies them one at a time from now on, which is slower. | Report it with the log. Restart the server when it suits you, to get the speed back. |
| <a id="event-1947"></a>1947 `REPLICATION_COMMIT_TIMING_EFFECTIVE` | Information | The times for commits that this server runs with, once at each start. | Nothing. |
| <a id="event-1948"></a>1948 `REPLICATION_DATABASE_IN_DOUBT` | Warning | A database holds commits this server cannot explain, most often because it was killed before it had closed its databases. The leader compares it with the others at once. 1951 follows if it is the same, and a halt if not. | Give the server more time to stop. If it was not killed, find out who opened the file. |
| <a id="event-1949"></a>1949 `REPLICATION_OUTSIDE_CHANGES_KEPT` | Warning | A database was changed while the server did not run. It is the cluster's only server with data, so it keeps the change. | If the change is not wanted, restore a backup ([backups](backups.md)). |
| <a id="event-1950"></a>1950 `REPLICATION_JOIN_DISCARDS_LOCAL_DATABASES` | Warning | The server joins with databases of its own, and `cluster.join.discard-local-databases` is on. They are replaced or dropped with its first snapshot. The entry names them. | If you need one of them, stop the server at once and copy its data directory. After 1910 they are gone, and only a backup has them. |
| <a id="event-1951"></a>1951 `REPLICATION_DOUBT_SETTLED` | Information | A database that was in doubt (1948 or 1991) was compared and is the same as on the other servers. | Nothing. |
| <a id="event-1952"></a>1952 `REPLICATION_ABORTED_CHANGE_KEPT` | Warning | A database keeps a change that the cluster's log aborted, because no other server could give this one its data. Another copy, such as a learner's, may lack the change. It is not logged when a loss of power took the abort from the log, and the change is kept all the same. | Run the consistency check, and reinstall each copy that differs from this server's. |

### Reasons of event 1942

| Reason | Which sessions ended |
|---|---|
| `hand-off` | Those served by the leader as it began to hand the leadership over. |
| `leadership-lost` | Those served by a server that has stopped leading. |
| `excluded` | Those served by a server that may not lead from now on. |
| `stopping` | Those served by a server that stops. |
| `leader-moved` | Those handed on to a server that has stopped leading. |
| `leader-found` | Those a server took while it knew no leader, now that there is one. |
| `misplaced` | A subscriber that wrote after the leadership had moved. |
| `evicted` | The least active ones of more than 65,536 ([1944](#event-1944)). |

Each session ends once its open transaction has ended, at the latest after the commit timeout and 5 seconds, which is 12 seconds by default.

## Index builds (1960 to 1968)

| Event | Level | What happened | What to do |
|---|---|---|---|
| <a id="event-1960"></a>1960 `REPLICATION_INDEX_BUILD_STARTED` | Information | An index is being built on this server, beside the writes. The entry names the index and the collection. | Nothing. |
| <a id="event-1961"></a>1961 `REPLICATION_INDEX_BUILD_STALLED` | Warning | An index waits for a server that has made no progress for ten minutes. The entry names it. Repeated every hour. | Look at that server: whether it runs, and has room and time to build ([index builds](index-builds.md)). |
| <a id="event-1962"></a>1962 `REPLICATION_INDEX_BUILD_RUN_FAILED` | Warning | Building an index failed on this server. It tries again after a pause. After three failures in a row on a server it waits for, the leader drops the build. The entry gives the code. | Look up the code, and mend the cause on this server ([index builds](index-builds.md)). |
| <a id="event-1963"></a>1963 `REPLICATION_INDEX_BUILD_ABANDONED` | Warning | The build of an index was dropped. The entry of the leader says why: `cancelled`, `run-failed`, `member-failed` or `outrun`, when rows changed faster than it could follow. The other servers log `applied`. | After `cancelled`, nothing: somebody ended it with `CANCEL INDEX BUILD`. Otherwise mend the cause on the server that 1962 or the leader's entry names, and run the statement again. After `outrun`, do it when every server that votes is up and fewer rows change. |
| <a id="event-1964"></a>1964 `REPLICATION_INDEX_BUILD_PUBLISHED` | Information | An index took effect on this server. The entry says how long it took. | Nothing. |
| <a id="event-1965"></a>1965 `REPLICATION_INDEX_BUILD_HELD_APPLY` | Warning, Error | An index took effect before this server had built it. Later changes of the database wait until it has. On the leader (Error) its writes are refused meanwhile. | Wait. It ends once the index is built, and `SHOW CLUSTER INDEX BUILDS` shows how far it is. If 1962 comes too, as on a full disk, mend what it names. |
| <a id="event-1966"></a>1966 `REPLICATION_INDEX_BUILD_DEFECTIVE` | Error | The record of an index build is damaged, and the build cannot go on. | See [index builds](index-builds.md), and report it with the log. |
| <a id="event-1967"></a>1967 `REPLICATION_INDEX_BUILD_PUBLISH_HELD` | Warning | Every server has built an index, but it has not taken effect for ten minutes, because the database takes no commits. Repeated every hour. | Look for a restore of that database, or for a halt. The index takes effect by itself afterwards. |
| <a id="event-1968"></a>1968 `REPLICATION_INDEX_BUILD_REFUSED` | Warning | The next step of an index build has been refused for ten minutes. `LOCK_TIMEOUT` means that a transaction on the collection stays open. Repeated every hour. | End the long transaction. The build keeps what it has and goes on. |

## Changes behind, lost writes and restores (1969 to 1977)

| Event | Level | What happened | What to do |
|---|---|---|---|
| <a id="event-1969"></a>1969 `REPLICATION_ENGINE_MARKS_UNWRITTEN` | Warning | The server could not write down how it left or found its databases. It goes on, and tries again as it stops. | Check the disk of `cluster.data-dir`. Until it is written, the server may not notice files that were changed while it was stopped. |
| <a id="event-1970"></a>1970 `REPLICATION_APPLY_QUEUE_SPILLED` | Warning | This server applies a database's changes more slowly than they arrive. They are read back from the disk now, and become visible later. Logged at most once a minute for each database. | If it repeats, look at the disk and the load of this server. `SHOW CLUSTER DATABASES` names the databases behind. |
| <a id="event-1971"></a>1971 `REPLICATION_APPLY_QUEUE_REFILLED` | Information | That database has caught up. | Nothing. |
| <a id="event-1972"></a>1972 `REPLICATION_ROLLBACK_EXPORTED` | Information | Somebody exported writes that a failover lost, with `EXPORT CLUSTER ROLLBACK`. The entry names the user, and counts what the script holds and what could not be exported. | For `written-durability-unknown`, check that the file is complete, or export again ([lost writes](lost-writes.md)). |
| <a id="event-1973"></a>1973 `REPLICATION_ROLLBACK_ARCHIVE_UNREADABLE` | Warning | An archive of lost writes cannot be read. The entry gives the file, the place and the reason. `CHECKSUM_MISMATCH` and `TRUNCATED` are damage. `SEAL_REFUSED` and `PROTECTION_MISMATCH` are a matter of keys. The others are `ENTRY_UNREADABLE` and `READ_FAILED`. | For damage, check the disk. For keys, add the storage key it had then to its key file, below the others ([lost writes](lost-writes.md)). |
| <a id="event-1975"></a>1975 `REPLICATION_RESTORE_STARTED` | Information | The restore of a database began. The database refuses commits with `REPLICATION_UNAVAILABLE` until it ends. | Nothing. |
| <a id="event-1976"></a>1976 `REPLICATION_RESTORE_INSTALLED` | Information | The restore is complete on this server, and the database takes commits again. | Nothing. |
| <a id="event-1977"></a>1977 `REPLICATION_RESTORE_ENDED_UNINSTALLED` | Warning | A restore ended without effect on this server. The database keeps the data it had, unless it was dropped since. The entry gives the code that says why ([below](#codes-of-event-1977)). | Mend the cause, and run `RESTORE DATABASE` again ([backups](backups.md)). |

### Codes of event 1977

| Code | What it means |
|---|---|
| `ENCRYPTION_KEY_MISSING` | A server lacks the key of the backup. |
| `RESOURCE_PRESSURE` | A server had too little memory or another resource. |
| `RESTORE_NO_SPACE` | A server had too little room on its disk. |
| `RESTORE_SPACE_UNKNOWN` | A server had started a moment ago and had not measured its disk. Run it again. |
| `RESTORE_DATABASE_NOT_OPEN` | The database was not open on a server. |
| `RESTORE_IMAGE_DAMAGED` | What a server received of the backup was not what the leader sent. |
| `RESTORE_ORIGIN_MISMATCH` | A server read another state from the backup than the leader. Report it. |
| `RESTORE_STALLED` | Within 30 minutes no majority of the servers was ready or made progress. |
| `RESTORE_INTERRUPTED` | The leadership moved before the backup was with the others. |
| `RESTORE_CANCELLED` | The statement was cancelled. |
| `RESTORE_DATABASE_DROPPED` | Somebody dropped the database. A server that catches up can log this for a restore that the cluster had finished before the drop. Then there is nothing to do. |

Any other code is the one a server failed with as it tried the backup ([error codes](../MqlReference/errors.md)).

## The check that compares the servers (1980 to 1992)

| Event | Level | What happened | What to do |
|---|---|---|---|
| <a id="event-1980"></a>1980 `REPLICATION_CONSISTENCY_CHECK_STARTED` | Information | The check that compares the servers' copies of a database began. The entry says why: `schedule`, `request`, `alarm` or `source`. | Nothing. |
| <a id="event-1981"></a>1981 `REPLICATION_CONSISTENCY_CHECK_PASSED` | Information | A majority of the servers with data holds the same, and none was found to differ. The entry names the servers that missed a part. | Nothing. |
| <a id="event-1982"></a>1982 `REPLICATION_CONSISTENCY_MISMATCH` | Critical | The copy of a server differs from what the majority holds. The entry names the server, the collection and what it does: a server that `halts` is reinstalled from the leader. | Nothing at once, since the server mends itself. Then find the cause on that server ([the check](consistency-check.md)). |
| <a id="event-1983"></a>1983 `REPLICATION_CONSISTENCY_UNRESOLVED` | Critical | The copies of a database differ, and which is right cannot be told, since no majority agrees or the server that differs has more indexes. The leader goes on, but no other server takes over from it. Repeated at each start. | Do not restart the leader now, and delete nothing. You have to decide which copy is right: follow [the check](consistency-check.md). |
| <a id="event-1984"></a>1984 `REPLICATION_CONSISTENCY_ALARM_CLEARED` | Warning | The alarm of 1983 is over on this server. The entry says why, and who ended it if somebody did. | Nothing. |
| <a id="event-1985"></a>1985 `REPLICATION_CONSISTENCY_CHECK_INCOMPLETE` | Warning | The check left out a part of a database, because too few servers could read it. Nothing wrong was found. The entry names each server and the reason. | Nothing once. If it repeats, look up the reason in [the check](consistency-check.md). |
| <a id="event-1986"></a>1986 `REPLICATION_CONSISTENCY_DIFFERENCE_WITHDRAWN` | Warning | The servers differed once, and were the same when they were compared again. No server was halted. | If it comes back, report it with the log. |
| <a id="event-1988"></a>1988 `REPLICATION_CONSISTENCY_DIFFERENCE_UNCONFIRMED` | Warning | The servers seemed to differ, and a second comparison could not settle it. No server was halted. The entry says who, where and why. | Bring back the servers it names as missing. The database is compared again by itself after about ten minutes ([the check](consistency-check.md)). |
| <a id="event-1989"></a>1989 `REPLICATION_CONSISTENCY_DIFFERENCE_UNSETTLED` | Warning | The servers differ, and the ones that could settle it are away. The entry names them. | Bring them back. After five minutes the alarm of 1983 follows. |
| <a id="event-1990"></a>1990 `REPLICATION_CONSISTENCY_MEMBER_NOT_COMPARED` | Warning | The servers named missed a part of a database in two checks in a row, so it is not known whether their copies are right. The entry gives the reasons. | Look up the reason in [the check](consistency-check.md), and mend it. |
| <a id="event-1991"></a>1991 `REPLICATION_INDEXES_DAMAGED` | Warning | A database opened without some of its indexes, because their pages were damaged. Its queries are answered, more slowly, and the indexes are built again. The entry names them. | Check the disk. 1951 follows when all is well, and 1992 if an index could not be built. |
| <a id="event-1992"></a>1992 `REPLICATION_INDEXES_LOST` | Critical | This server could not rebuild a damaged index that the others have. It halted with `CONSISTENCY_MISMATCH`, detail `INDEX_DAMAGED`. | Nothing at once, since the server reinstalls itself from one that has the index. Check the disk ([recovery](recovery.md)). |

## See also

- [Cluster events](events.md) — look up an event of the cluster, its connections or its license.
- [How writes are replicated](replication.md) — see when a commit is safe, and what it waits for.
- [Check that every server holds the same data](consistency-check.md) — decide what to do when the copies differ.
- [Repair a server that stopped](recovery.md) — look up the code of a halt.
- [Monitor a cluster](monitoring.md) — choose what to alert on.
