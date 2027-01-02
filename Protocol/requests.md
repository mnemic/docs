# Requests

Everything a client asks a database to do travels as one kind of request, `ExecuteMql`: the text of one MQL statement, its parameters and a few delivery options. The server runs a connection's requests one at a time, in order, and answers each with a short sequence of frames that ends in exactly one terminal frame, which also reports what the session holds afterwards. This page describes the request, the answers, the session-state byte, how a client sends several requests without waiting (pipelining) and how it cancels one. The [framing](framing.md) page defines frames and the notation used below, and what statements do is in the [MQL reference](../MqlReference/README.md).

## Request identifiers

Every request — ExecuteMql, and the [Connect](connection.md#connect) and [ResetSession](connection.md#resetsession) controls — begins with a request identifier, an unsigned 32-bit integer the client chooses. Every frame of the answer repeats it, and a [CancelRequest](#cancellation) names it.

- A client must not use the identifier `0`. A request whose identifier is `0`, or whose body is too short to carry an identifier, closes the connection without an Error, and so does a [CancelRequest](#cancellation) that names `0` ([malformed frames](framing.md#malformed-frames)). The server uses `0` only in the Error answering a frame of an opcode it does not take whose body is shorter than four bytes ([opcodes](framing.md#opcodes)).
- An identifier names one request at a time. Connect, ResetSession and ExecuteMql share one identifier space. A request whose identifier names a request still awaiting its answer closes the connection without an Error ([malformed frames](framing.md#malformed-frames)).
- An identifier is free again once the client has read the last frame of its request's answer: the Ok, the MqlOk, the ResultEnd or the Error ([answers](#answers)). That holds for a cancelled request too, whose answer the client reads as any other. The server sends no frame of the old request after it.
- A client that counts up from 1 needs no list of the identifiers in use. The .NET client does so, and opens a new connection once it has used every identifier.
- A ResetSession clears what a session holds, never what makes a connection unusable. A pool closes a connection rather than resetting it once its client has used every identifier, or has read a malformed server frame, which faults the whole connection ([malformed frames](framing.md#malformed-frames), [ResetSession](connection.md#resetsession)). A malformed request body is no such fault: the server answers it with [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request), and the connection keeps serving.
- Ping and CancelRequest carry no identifier of their own and get none.

## ExecuteMql

An `ExecuteMql` frame (`0xA0`) carries one statement:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | Unsigned 32-bit request identifier ([request identifiers](#request-identifiers)). |
| 1 | `flags` | The request's delivery options ([flags](#flags)). |
| 4 if `flags` has `0x04` | `pageOffset` | Signed 32-bit offset of the page's first row, `0` to `2147483647`. |
| 4 if `flags` has `0x04` | `pageLimit` | Signed 32-bit number of rows in the page, `1` to `2147483647`. |
| 16 if `flags` has `0x10` | `txId` | The transaction the statement commits in on its own, as a GUID in RFC 9562 byte order ([GUID](values.md#guid)), never all zero ([named transactions](#named-transactions)). |
| 4 if `flags` has `0x20` | `maxStalenessMs` | Unsigned 32-bit number of milliseconds the data may be behind, `0` to `3600000` ([declared reads](server-groups.md#declared-reads)). |
| 8 if `flags` has `0x20` | `minPosition` | Signed 64-bit position the data must have reached, or `-1` for none ([positions](server-groups.md#positions)). |
| 4 | `mqlLen` | Signed 32-bit byte length of `mql`, never negative. |
| n | `mql` | The text of one MQL statement, strict UTF-8, sent as written. |
| 2 | `paramCount` | Unsigned 16-bit number of parameters, including `0`. |
| … | `parameters` | `paramCount` parameter entries ([parameters](#parameters)). |

Nothing follows the last parameter. A body that breaks any rule of this page is malformed: the server answers it with an Error classed [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) whose message names the field, runs nothing, and ends the session's open work in its place ([pipelining and transactions](#pipelining-and-transactions)).

### Flags

| Bit | Option | Effect |
|---|---|---|
| `0x01` | Total count | The terminal [ResultEnd](#resultend) carries the number of rows the statement returns instead of `-1`. With a page, it is the number of the statement's rows of which the page is part. |
| `0x02` | Read sources | The [result schema frame](#result-schema-frame) carries the read sources of its columns ([read sources](../MqlReference/read-sources.md)). |
| `0x04` | Page | The answer carries only rows `[pageOffset, pageOffset + pageLimit)` of the statement's result, and the two page fields follow the flags ([paging](../MqlReference/queries.md#paging-a-statements-result)). |
| `0x08` | Commit outcome | An [Error](#error) answering the request says whether its failure left a commit of the request in doubt, and names that commit's transaction ([unknown commit outcomes](#unknown-commit-outcomes)). |
| `0x10` | Transaction id | The statement commits in the transaction `txId` names, which follows the page fields, or the flags without a page ([named transactions](#named-transactions)). |
| `0x20` | Read | The statement only reads, from data as old as `maxStalenessMs` allows and at least at `minPosition`. The server refuses a statement that writes ([declared reads](server-groups.md#declared-reads)). Never with `0x10`. |

Every other bit must be zero. None of the options changes what the statement computes. A request that asks for read sources or a page around a statement that reads no rows, such as a write, DDL, `SUBSCRIBE` or transaction control, is answered with [`User / FEATURE_NOT_SUPPORTED`](../MqlReference/errors.md#feature_not_supported) before the statement runs ([request options](../MqlReference/connecting.md#request-options)).

### Named transactions

A request that sets flag `0x10` names the transaction its statement commits in on its own, so its client knows the transaction before the commit: when the answer never arrives, it can ask by that id whether the commit took effect, of whatever keeps a record of the database's commits, or look for the statement's effect in its data. The id goes to one commit, the statement's own:

- a write's rows commit under it, on every attempt the server makes of them;
- a structural statement that commits on its own, such as `CREATE DIAGRAM` or an online `CREATE INDEX`, gives it to the commit that makes the change.

Any other commit the statement makes, such as one that creates a catalog it needs, takes an identifier of its own. Once a commit under the id may have taken effect, no later commit takes it. Outside a transaction and a migration, a statement that commits nothing, such as a query or `BEGIN TRANSACTION`, runs as without the flag. A statement that acts on the server rather than the session's database, such as `CREATE DATABASE`, `DROP DATABASE`, `REOPEN DATABASE`, `RESTORE DATABASE` or `BACKUP SERVER`, runs outside the session's transaction and always runs as without the flag: the commits it makes take identifiers of their own.

On a server that belongs to a [server group](server-groups.md), the server has the group record the id of such a statement before it runs. When the answer is lost, [`SHOW TRANSACTION OUTCOME`](../MqlReference/transactions.md#ask-what-became-of-a-transaction) then says `unknown`, never `not-committed`. This holds for every statement that does not commit under the id:

- a statement that acts on the server;
- a statement that changes users, roles or grants;
- a backup, a restore and a maintenance statement such as `ANALYZE`.

When the group cannot record the id, the statement is refused before it runs.

Any other request that sets the flag is refused with [`User / INVALID_TRANSACTION_STATE`](../MqlReference/errors.md#invalid_transaction_state) before its statement runs:

- Inside a transaction or a migration, whatever the statement, including a query or `COMMIT`. A statement there commits in the transaction or migration rather than on its own.
- When an active transaction already holds the id.

Like any failed statement, the refusal ends the transaction or migration. A `txId` of all zero bytes is malformed.

The server keeps no record of the ids it was given: a later request may name the same id again, and its statement commits again. The flag identifies the commit and deduplicates nothing. Servers of the 1.0 releases do not know the flag and answer a request that sets it with [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request), so a client sets it only when its application asked for it.

## Parameters

A statement refers to a parameter as `@name`, and the request supplies its value. Each parameter entry is:

| Bytes | Field | Meaning |
|---|---|---|
| 1 | `nameLen` | Unsigned 8-bit byte length of `name`, `0` to `255`. |
| n | `name` | The parameter's name without its `@`, strict UTF-8. |
| 1 | `tag` | The value's type tag ([parameter tags](values.md#parameter-tags)). |
| … | `value` | The value in that tag's encoding, and nothing for the null tag `0`. |

- Names are compared exactly, character by character with case: `@value` binds only the name `value`. Two entries with the same name make the body malformed.
- A request carries at most 65 535 parameters, and the body must hold at least two bytes for each declared entry. A count that cannot fit the bytes that remain is malformed.
- A tag outside the table, or a value outside its type's domain, is malformed ([values](values.md)).
- How a statement uses its parameters, and which positions accept them, is in [parameters](../MqlReference/parameters.md). A parameter the statement references but the request does not supply is refused with [`User / UNKNOWN_PARAMETER`](../MqlReference/errors.md#unknown_parameter).

## Pending-request budget

The server queues the requests it has read behind the one it is running. The queue holds at most 64 requests, and the bodies of the queued requests, without their opcodes, at most 16 777 216 bytes together. Connect, ResetSession and ExecuteMql count. Ping and CancelRequest do not, and the server handles them even when the queue is full.

A request that does not fit is refused at once with an Error classed [`ResourcePressure / REQUEST_QUEUE_FULL`](../MqlReference/errors.md#request_queue_full). The refusal leaves before the answers of the requests queued ahead of it, so it can arrive out of order, and its [session state](#session-state) is the one at the moment of the refusal. Its effect on the session waits for its turn: once every request accepted before it ran, an open transaction becomes abort-only and an open migration rolls back, as if a failed statement stood in its place.

A client that keeps at most 64 requests awaiting their terminal answers, including the running one, whose bodies together are at most 16 777 216 bytes, never meets this refusal. One request of the largest body a frame allows always fits a connection with nothing else in flight.

## Pipelining and transactions

The server runs a connection's requests one at a time, in the order it read them, each through its terminal answer, including its rows. It keeps reading frames while a request runs, so a client may send further requests before reading the earlier answers. Answers arrive in the order their requests were sent, except a [budget refusal](#pending-request-budget), which arrives at once. A request cancelled while it is queued is answered in its turn ([cancellation](#cancellation)). Different connections run concurrently, so a client that wants statements to run in parallel opens more connections.

A request is a frame the client wrote. One the client withdraws before writing it, such as a statement of a batch still waiting for room in the [pending-request budget](#pending-request-budget), never reaches the server and has no effect on the session: only a request the server received can make a transaction abort-only in its place.

A frame the client began to write and did not finish, such as one whose write was cancelled part way, leaves the stream inside a frame, and the server reads the next bytes the client writes as the rest of it ([end of stream](framing.md#end-of-stream)). A client whose write of a frame stopped part way must therefore close the connection, and report every request still awaiting its answer as having an unknown outcome.

- **Behind a successful `BEGIN` only.** A client must send a transaction's statements only after it read a successful answer to its `BEGIN TRANSACTION`. A refused or cancelled `BEGIN` opens nothing, and the statements queued behind it would each run and commit on their own.
- **Unrun requests abort.** Inside an open transaction, every request the session does not run — refused over the budget, cancelled before it started, refused by authorization, or malformed — makes the transaction abort-only in its place, as a failed write does: the statements behind it are refused and a `COMMIT` behind it commits nothing ([transactions](../MqlReference/transactions.md#a-failed-statement-aborts-the-transaction)).
- **Commit last.** A failed read leaves a transaction committable, so a client must send `COMMIT` only after it read a successful answer to every statement of the transaction, never pipelined behind them.
- **An MqlOk answering COMMIT committed.** A `COMMIT` that commits nothing is answered with an Error, never with an MqlOk: [`User / TX_ABORTED`](../MqlReference/errors.md#tx_aborted) for a transaction that is abort-only or that the session lost, [`User / INVALID_TRANSACTION_STATE`](../MqlReference/errors.md#invalid_transaction_state) when no transaction is open or the session only joined it, and a `Conflict`-class code when the commit met a conflicting transaction ([transactions](../MqlReference/transactions.md)). A `COMMIT` its database's fence refuses fails with the class and code the fence gives instead, `User / ENGINE_READ_ONLY` unless the role's plugin gave its own ([fenced databases](../MqlReference/health.md#read-only-draining-and-fenced-databases), [transaction errors](../MqlReference/transactions.md#errors)). Its [session state](#session-state) says what the session still holds. After a refused `COMMIT` the transaction is over, bit `0x01` clear, and a client sends no `ROLLBACK`, with two exceptions. A `COMMIT` that never ran (cancelled before it ran, refused over the budget, malformed) leaves the transaction held and abort-only with bit `0x01` set. A `COMMIT` that a session which joined a transaction sends leaves bit `0x02` set until the transaction's creator ends it. A `COMMIT` that a [SessionTerminated](push.md#sessionterminated) notice fails never ran either, and the session's end rolled its transaction back ([session termination](connection.md#session-termination)).
- **Lost transactions.** When the server rolls back an idle transaction ([idle limits](connection.md#idle-limits)) or one its fenced database would refuse to commit, or the creator of a transaction the session joined ends it, the session refuses every statement with [`User / TX_ABORTED`](../MqlReference/errors.md#tx_aborted) until `ROLLBACK`, and a `COMMIT` ends it, reporting that nothing was committed. After a fenced rollback that `COMMIT` fails with the class and code the fence gives, unless a failed statement had already aborted the transaction. A session whose `Connect` asked for [`LostTransactionRefusal`](connection.md#features) reads that class and code for every other statement too, in place of `TX_ABORTED`, so a client decides whether to run the transaction again by the class whichever statement meets the loss. No statement pipelined behind the loss runs outside the transaction it was sent into.
- **Migrations one at a time.** A migration ends at its first failed or unrun statement and nothing resumes it, so the statements queued behind that one run outside it, and its DML commits on its own. A client must send a migration's statements one at a time, each after the answer to the one before ([migrations](../MqlReference/migrations.md#a-failed-statement-ends-the-migration)).

A client can therefore run a list of statements as one atomic batch in about three round trips:

1. Send `BEGIN TRANSACTION` and read its answer. Stop if it is an Error.
2. Send the statements back to back within the [budget](#pending-request-budget), read their answers in order, and send more as answers free room.
3. When every answer succeeded, send `COMMIT` and report its answer.
4. At the first Error, or when the caller cancels the batch, send one [CancelRequest](#cancellation) for every statement written and still unanswered, withdraw the statements not written yet, which then never reach the server, read each written statement's answer to its terminal frame, and, when the last answer's session state still holds a transaction, send `ROLLBACK` and read its answer. Report the first failure. Nothing the batch sent can commit, since `COMMIT` was never sent.
5. When those answers do not arrive within a bound the client sets (the .NET client allows 5 seconds), close the connection. Its end rolls the session back ([closing](connection.md#closing)).

A list with a `COMMIT`, a `ROLLBACK` or a `BEGIN` of its own needs more care, since a `COMMIT` written behind a failed read would commit. A client must send such a statement only after it read a successful answer to every statement before it, and nothing behind it before its own. Where the last answer's session state reports no transaction, each statement commits on its own, so the client must send them one at a time ([batches](../Clients/conventions.md#batches-that-end-their-transaction-themselves)).

## Answers

Each request is answered by frames that carry its request identifier, ending in exactly one terminal frame. Ping is answered by a Pong ([heartbeat](connection.md#heartbeat)), and CancelRequest is not answered at all.

| Request | Answer |
|---|---|
| Connect | One Ok ([Connect-Ok](connection.md#connect-ok)), or one Error. |
| ResetSession | One Ok ([Reset-Ok](connection.md#reset-ok)), or one Error. |
| ExecuteMql, answered with rows | One [ResultSchema](#result-schema-frame), zero or more [Row](#row-frame) frames, then one [ResultEnd](#resultend), or one [Error](#error) after any of them. |
| ExecuteMql, answered without rows | One [MqlOk](#mqlok), or one Error. |

In a session whose `Connect` asked for it, one [StatementAnnotations](#statementannotations) may come right before an ExecuteMql's terminal frame, after any rows. It carries values server plugins set on the answer and ends nothing.

A query answers with rows, and so does a statement whose outcome is rows, such as a write with `RETURNING` or a `LIST`, and most other statements answer with MqlOk. A client does not predict which: it reads the first frame of the answer. An Error that follows a ResultSchema or rows ends the answer, and the rows before it are not a result. A client that holds an answer's rows until its terminal frame discards them and reports the Error. One that hands rows to the application as they arrive leaves those it handed over delivered and reports the Error at the application's next read of the rows.

A client must treat as malformed, and so as a fault of the connection ([malformed frames](framing.md#malformed-frames)):

- a frame whose request identifier names no request awaiting its answer, never sent or already answered;
- a frame of a request sent behind one that still awaits its terminal frame, except the Error refusing a request over the [pending-request budget](#pending-request-budget), [`ResourcePressure / REQUEST_QUEUE_FULL`](../MqlReference/errors.md#request_queue_full), as the request's first and only frame;
- an Ok answering an ExecuteMql, or a ResultSchema, Row, ResultEnd or MqlOk answering a Connect or ResetSession;
- a Row or ResultEnd before the ResultSchema, a second ResultSchema, or an MqlOk after the ResultSchema;
- a StatementAnnotations on a session whose `Connect` did not ask for it, or before its Connect-Ok;
- a StatementAnnotations answering a Connect or ResetSession, a second one for the same request, or a ResultSchema or Row after it;
- any frame of a request after its terminal frame;
- a frame of the answer whose body is malformed, a Row included that does not fit the schema the ResultSchema declared ([rows](rows.md)).

## Result schema frame

A ResultSchema frame (`0xA5`) opens an answer with rows and describes their columns.

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The request answered. |
| n | `schema` | The rest of the body: the result schema, with its polymorphic mapping and, when the request set flag `0x02`, its read sources ([result schema](result-schema.md)). |

## Row frame

A Row frame (`0xA4`) carries one row of the answer, in the order the statement returns them.

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The request answered. |
| n | `row` | The rest of the body: one row document laid out by the answer's result schema ([rows](rows.md)). |

The server sends rows in batches, so rows can arrive some time after the ResultSchema. Push frames and Pongs can arrive between them ([routing incoming frames](framing.md#routing-incoming-frames)).

## ResultEnd

A ResultEnd frame (`0xA2`) ends an answer with rows. Its body is exactly 14 bytes:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The request answered. |
| 1 | `sessionState` | What the session holds once the request settled ([session state](#session-state)). |
| 1 | `statementOutcome` | `0`: the rows of a query, a prefix a client discards when it cancelled the request. `1`: the rows of a statement that ran to completion, such as a write's `RETURNING` or a `LIST`, which are that statement's outcome and which a client reports even when it cancelled the request ([cancellation](#cancellation)). No other value is defined. |
| 8 | `totalCount` | Signed 64-bit total count when the request set flag `0x01` ([flags](#flags)), or `-1`, meaning no count, when the statement reports none. It is always `-1` when the request did not set the flag, and any other value is then malformed. No other negative value is defined. |

## MqlOk

An MqlOk frame (`0xA3`) answers a statement that returns no rows:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The request answered. |
| 1 | `sessionState` | What the session holds once the request settled ([session state](#session-state)). |
| 1 | `resultKind` | `1`: an affected count, the outcome of a statement that counts the documents it changed, such as a write, which may be zero. `2`: done, with no count. No other value is defined. |
| 8 | `affectedCount` | Signed 64-bit number of documents the statement affected, never negative. It is always `0` when `resultKind` is `2`. |
| 2 | `messageLen` | Unsigned 16-bit byte length of `message`. |
| n | `message` | A message for people, strict UTF-8, possibly empty, such as `Transaction started: …`, never parsed for meaning. Cut like an [Error](#error) message when longer than 65 535 bytes. |
| 1 | `hasTxId` | `1` when a transaction identifier follows, otherwise `0`. |
| 16 if `hasTxId` = 1 | `txId` | The transaction's identifier as a GUID in RFC 9562 byte order ([GUID](values.md#guid)): present in the answer to `BEGIN TRANSACTION`, naming the transaction it began, and to `JOIN TRANSACTION`, naming the transaction joined. It is the identifier `JOIN TRANSACTION` names ([transactions](../MqlReference/transactions.md)). |
| 1 | `hasSubscriptionId` | `1` when a subscription identifier and its kind follow, otherwise `0`. |
| 2 if `hasSubscriptionId` = 1 | `subscriptionIdLen` | Unsigned 16-bit byte length of `subscriptionId`, `1` to `255`, as in every [push frame](push.md#delivery). |
| n if `hasSubscriptionId` = 1 | `subscriptionId` | Strict UTF-8: present in the answer to `SUBSCRIBE`, naming the subscription its [push frames](push.md) carry and `UNSUBSCRIBE` names. |
| 1 if `hasSubscriptionId` = 1 | `subscriptionKind` | The subscription's [kind](push.md#subscription-kinds), which decides the pushes the identifier carries: `1` change, `2` dependency, `3` plugin. No other value is defined. |

A client must take a subscription's identifier and kind from these fields, never from the message or the statement, and must start routing that subscription's pushes before it reads the next frame: the server writes the answer before any push of the subscription, and the first push can follow it at once ([push frames](push.md#delivery)).

## StatementAnnotations

A StatementAnnotations frame (`0xA6`) carries the values server plugins set on the answer to an ExecuteMql. The server sends it only to a session whose `Connect` asked for it ([features](connection.md#features)), and only when a plugin or the server set a value. It comes at most once for a request, after the answer's rows and right before its terminal frame: a ResultEnd, an MqlOk or an Error. It ends nothing, so a client that asked reads the answer as one that did not, with the values beside it.

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The request answered. |
| 1 | `count` | The number of values, `1` to `16`. |
| per value | values | `count` values, each laid out as the next table shows. |

Each value:

| Bytes | Field | Meaning |
|---|---|---|
| 1 | `nameLen` | Unsigned 8-bit byte length of `name`, `3` to `127`. |
| n | `name` | `namespace.name` in ASCII: two parts joined by one dot, each a lower-case letter or `_` followed by lower-case letters, digits and `_`, at most 63 characters. The namespace is a session-parameter namespace of the plugin that set the value, or `mnemic`, which is the server's own ([positions](server-groups.md#positions)). |
| 1 | `tag` | The value's type: `1` text, `3` integer, `5` flag. No other value is defined. |
| 4 + n, 8 or 1 | `value` | Text: a signed 32-bit length from `0` to `256`, then that many bytes of strict UTF-8. Integer: a signed 64-bit integer. Flag: `0` for false or `1` for true. |

The names of one frame are distinct, and its whole body, including `requestId`, is at most 4,096 bytes. The values come in the order each name was first set, and a value set again keeps its place and takes the later value. The protocol gives a meaning only to the names of the namespace `mnemic`, which come first and which no plugin can set ([positions](server-groups.md#positions)). Every other name is its plugin's, and a client hands the values to the application beside the answer, as they came.

The server runs its plugins' annotators for every ExecuteMql it answers itself, including one it refuses before the statement runs, such as text that does not parse. A request refused over the [pending-request budget](#pending-request-budget) carries no values, and neither does an answer on a session that did not ask, though the plugins still run for it.

## Error

An Error frame (`0x81`) ends the answer to a request that failed or was refused:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The request answered. |
| 1 | `sessionState` | What the session holds once the request settled ([session state](#session-state)). |
| 2 | `messageLen` | Unsigned 16-bit byte length of `message`. |
| n | `message` | A message for people, strict UTF-8. A message longer than 65 535 bytes is cut to whole characters and ends with `…` (U+2026). |
| 1 | `errorClass` | The error's class ([error classes](#error-classes)). |
| 1 | `codeLen` | Unsigned 8-bit byte length of `code`, never `0`. |
| n | `code` | The error's stable code, such as [`UNIQUE_VIOLATION`](../MqlReference/errors.md#unique_violation), strict UTF-8 ([errors](../MqlReference/errors.md#classified-error-surface)). |
| 1 if the request set `0x08` | `outcome` | `0`: the failure left no commit of the request in doubt. `1`: the commit of the transaction `txId` names may have taken effect. No other value is defined. |
| 16 if `outcome` = 1 | `txId` | The transaction's identifier as a GUID in RFC 9562 byte order ([GUID](values.md#guid)), as in an [MqlOk](#mqlok), never all zero. |

A client decides what to do from the class and the code, never from the message.

### Unknown commit outcomes

A commit can end without its client learning whether it took effect, as when a server plugin that takes part in each commit failed without refusing it ([`COMMIT_OUTCOME_UNKNOWN`](../MqlReference/errors.md#commit_outcome_unknown)), or when the database's log write failed after the commit reached it ([`WAL_FLUSH_FAILED`](../MqlReference/errors.md#wal_flush_failed)). The class and code say that the outcome is unknown. A request that sets the commit outcome flag `0x08` is also told which transaction it concerns:

- Every Error answering such a request ends with `outcome`, whatever ended the request: a failure of its statement, a refusal over the [pending-request budget](#pending-request-budget), a [cancellation](#cancellation), the session's termination, or a malformed body whose `flags` byte names no undefined bit.
- `outcome` is `1` when the commit may have taken effect: an autocommit statement's own transaction, the one the request named when it set `0x10` ([named transactions](#named-transactions)), the transaction a `COMMIT` ends, or the one an engine statement such as `COMMIT MIGRATION` committed in. A session joined to a transaction whose commit went in doubt is told the joined transaction ([`JOIN TRANSACTION`](../MqlReference/transactions.md#join-transaction)).
- `outcome` is `0` for every other failure, which left nothing of the request in doubt. A `WAL_FLUSH_FAILED` that refuses a later write while writes are quarantined is one: that write published nothing.

Any statement may set the flag, and it changes no answer but an Error. A request without it is answered as above without the two fields, byte for byte as servers of the 1.0 releases answer it. Those servers do not know the flag, so they answer a request that sets it with [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) and no `outcome`, and one they have not read yet with its own code and no `outcome`, such as a refusal over the pending-request budget or the cancellation of a request its session's end ended before it ran. A client that set the flag therefore accepts an Error that ends after its `code`, whatever the code, as one that names no transaction, and sets the flag only when its application asked for it.

### Error classes

| Byte | Class | Meaning |
|---|---|---|
| `0` | `User` | The request is wrong: invalid statement, constraint violation, missing privilege. Not retryable unchanged. |
| `1` | `Transient` | Temporary contention or backpressure. Nothing the request asked for was committed. Back off and retry. |
| `2` | `Conflict` | A write conflict between transactions. Retry the whole transaction. |
| `3` | `Cancellation` | The statement was cancelled — by the client, a timeout, an operator, shutdown, or a drop or close of its database — or the session was terminated. |
| `4` | `Validation` | A schema or constraint validation failure. |
| `5` | `ResourcePressure` | A memory, disk or connection budget was exceeded. It may pass under lower load. |
| `6` | `StructuralCorruption` | Proven corruption of stored data. The affected database refuses ordinary statements until it is repaired. |
| `7` | `ContractViolation` | An engine invariant broke, a defect of the server. |
| `8` | `PluginFault` | A plugin hook failed or timed out. |
| `9` | `Internal` | A failure no other class covers. |

Any other byte is malformed. The policy each class implies, and every code, is in [errors](../MqlReference/errors.md#classified-error-surface). The protocol itself answers with these codes:

| Class / code | When |
|---|---|
| [`User / AUTHENTICATION_REQUIRED`](../MqlReference/errors.md#authentication_required) | An ExecuteMql before a `Connect` succeeded. |
| [`User / NO_DATABASE_SELECTED`](../MqlReference/errors.md#no_database_selected) | A statement that needs a database on a [server-level connection](connection.md#server-level-connections). |
| [`User / FEATURE_NOT_SUPPORTED`](../MqlReference/errors.md#feature_not_supported) | Read sources or a page asked for around a statement that reads no rows ([flags](#flags)), or a `minPosition` on a server without a group ([declared reads](server-groups.md#declared-reads)). |
| [`User / INVALID_STATEMENT`](../MqlReference/errors.md#invalid_statement) | A statement that is no plain read in a request that declares a read ([declared reads](server-groups.md#declared-reads)). |
| [`User / UNKNOWN_OPCODE`](../MqlReference/errors.md#unknown_opcode) | A frame with an opcode the server does not take from a client. |
| [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) | A Connect, ResetSession or ExecuteMql body that breaks its layout ([malformed frames](framing.md#malformed-frames)). |
| [`User / TX_ABORTED`](../MqlReference/errors.md#tx_aborted) | A statement in a transaction the session lost ([pipelining and transactions](#pipelining-and-transactions)), or, to a session that asks for the refusal a lost transaction names, the class and code that loss names instead, when its cause gave one. |
| [`ResourcePressure / REQUEST_QUEUE_FULL`](../MqlReference/errors.md#request_queue_full) | A request over the [pending-request budget](#pending-request-budget). |
| [`Cancellation / CANCELLED`](../MqlReference/errors.md#cancelled) | A request the client [cancelled](#cancellation) before it completed. |
| [`Cancellation / SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated) | A request of a session the server is ending ([session termination](connection.md#session-termination)). |
| [`Internal / INTERNAL_ERROR`](../MqlReference/errors.md#internal_error) | A failure of the server no classifier names. |

## Session state

Every terminal answer to a request — ResultEnd, MqlOk and Error — carries, right after the request identifier, one byte that says what the session holds once that request settled. A pool reads it to tell a session it can hand to another tenant from one that needs a [ResetSession](connection.md#resetsession) first. No client needs to read the statements it sent to know.

| Bit | Name | The session holds |
|---|---|---|
| `0x01` | Transaction | A transaction it began with `BEGIN TRANSACTION`, abort-only or not, which its `COMMIT` or `ROLLBACK` ends, or a transaction it lost, which refuses its statements with [`TX_ABORTED`](../MqlReference/errors.md#tx_aborted), or, to a session that asks for the [refusal a lost transaction names](connection.md#features), with the refusal the loss names, until `ROLLBACK`. |
| `0x02` | Joined transaction | Another session's transaction it joined with `JOIN TRANSACTION`, which only that session commits or rolls back. |
| `0x04` | Migration | A migration begun with `BEGIN MIGRATION`. |
| `0x08` | Settings | Settings `SET` changed from the ones the session opened with: the statement timeout or a session parameter. A value the session's connect gave ([ConnectWithSessionParameters](connection.md#connectwithsessionparameters)) is not a change and sets no bit. |
| `0x10` | Subscriptions | One or more subscriptions, change or plugin, that the server has not begun to end on its own. |

- `0x00` is a session that holds nothing. At most one of `0x01`, `0x02` and `0x04` is set, and no other bit is defined. Any other byte is malformed.
- The byte is the server's own account of the session, whatever the statement was: a refusal, a cancellation and a budget refusal report the state too.
- Connect-Ok and Reset-Ok carry no byte: after either the session holds nothing.
- What the server changes on its own between requests — rolling an idle transaction back, ending a subscription a drop removed — only removes state, and shows in the next answer. A transaction the server rolled back keeps bit `0x01` until the session's `ROLLBACK` or `COMMIT`, because the session still refuses its statements until then. A subscription the server ends with [SubscriptionEnded](push.md#subscriptionended) stops counting toward bit `0x10` once the server began to end it, before it writes the frame, so the answer to any request a client sends after it read the frame reports the bit clear when it was the session's last subscription.
- A budget refusal reports the state when it was refused, and it can arrive before the answers of requests read before it, so the last byte read is not always the latest state. A client that pools connections must treat a session as holding state once any answer since its last successful Connect or ResetSession reported a nonzero byte, and reset it before reuse.

## Cancellation

A CancelRequest frame (`0x62`) asks the server to stop one ExecuteMql of the same connection:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `targetRequestId` | The request identifier of the ExecuteMql to cancel. The body is exactly these four bytes. |

- **No acknowledgement.** The server sends nothing for a CancelRequest. The target's own terminal frame settles it.
- **What it applies to.** An ExecuteMql of this connection still awaiting its answer, queued or running. A CancelRequest that names any other nonzero identifier — unknown, already answered, a Connect or a ResetSession — does nothing. It cannot reach another connection's requests. An operator cancels those with `CANCEL QUERY` ([cancellation](../MqlReference/cancellation.md)).
- **When the server reads it.** At once, even while the target runs and others are queued. A CancelRequest before a `Connect` has succeeded, with a body of other than four bytes, or naming the identifier `0`, closes the connection ([malformed frames](framing.md#malformed-frames)).
- **A queued target** never runs: it is answered in its turn, after the answers of the requests sent before it, with [`Cancellation / CANCELLED`](../MqlReference/errors.md#cancelled) (`Statement cancelled.`), and inside a transaction it makes the transaction abort-only in its place ([pipelining and transactions](#pipelining-and-transactions)).
- **A running target** stops at its next cancellation point and is answered with a `Cancellation`-class Error, possibly after some of its rows. A statement that already ran to completion when the cancel arrived is answered with its outcome instead: a write that committed, or staged its changes in an open transaction, is answered with its MqlOk or with all of its `RETURNING` rows and a ResultEnd whose `statementOutcome` is `1`, never with a cancellation.

A client that cancelled a request must read the request's answer to its terminal frame and report it by this rule, so that a committed write is never reported as cancelled. Until that frame it holds the rows that arrive, which may be a statement's outcome, only up to a bound of its own. When they pass it, it closes the connection and reports the outcome as unknown, so that its memory stays bounded:

| Terminal frame | The client reports |
|---|---|
| MqlOk | The statement's result, as if it had not cancelled. |
| ResultEnd with `statementOutcome` `1` | The rows and the ResultEnd as the statement's result. |
| ResultEnd with `statementOutcome` `0` | Cancellation. It discards the rows. |
| Error with class `Cancellation` | Cancellation. |
| Error with [`Transient / STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained) or [`Transient / CATALOG_PUBLICATION_RETRY`](../MqlReference/errors.md#catalog_publication_retry) | Cancellation. The database stopped the statement as the client cancelled it, so it did nothing, and a caller who asked to stop is not told to retry. |
| Error with any other class | That error. |

A client that stops waiting for the terminal frame, or that could not deliver its CancelRequest, cannot know what the statement did or what the session holds, and must close the connection. It must not reuse the request's identifier in any case. The .NET client waits 5 seconds. A client cannot cancel a Connect or a ResetSession: one that stops waiting for either must close the connection. Statement timeouts end a statement the way a cancel does, with a `Cancellation`-class Error ([statement timeouts](../MqlReference/cancellation.md)).
