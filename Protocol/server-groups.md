# Server groups

Several servers may hold the same data. One of them takes writes and the others only read, and which one takes writes can change while clients are connected. Such servers are a *server group*. A server that belongs to one tells it to a signed-in client that asks: which servers there are, which one takes writes, and what it serves itself. The server alone tells of no group. A server plugin may provide one.

This page describes what a client asks for, the report it reads and when it arrives, the request flag that declares a read, and the values that carry a position. The [framing](framing.md) page defines frames and the notation. What every client does with a report is in the [client conventions for server groups](../Clients/server-groups.md).

## What a client asks for

A client asks with two bits of its `Connect`'s [`features`](connection.md#features):

| Bit | Value | Effect |
|---|---|---|
| `ServerGroup` | `16` | The session's [Connect-Ok](connection.md#connect-ok) carries a [report](#the-report) when the server has one, and later reports arrive as [ServerGroup](push.md#servergroup) frames. |
| `ServedHere` | `32` | The server the client reached serves the session itself and asks no session router ([routed sessions](connection.md#routed-sessions)). A client that follows the group itself sets it, since it chose this server. |

The bits are independent. A session that did not ask for `ServerGroup` reads every byte as before, whatever the server knows. A `Connect` without `ServedHere` may still be routed, and then the report is the one of the server that serves the session.

| Client | Server | What the client reads |
|---|---|---|
| Asks for neither | Any | What it read before these bits existed. |
| Asks | A 1.0 server | [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) for a `Connect` with `features`. The client sends it again without them ([features](connection.md#features)), and no group is told. |
| Asks | A server without a group | A Connect-Ok that ends after `serverVersion`: this server tells of no group. |
| Asks | A server of a group | A Connect-Ok with a report. |

A client sends the [Read flag](#declared-reads) and asks [what became of a transaction](../MqlReference/transactions.md#ask-what-became-of-a-transaction) only once a server told it of a group. A field added later gets a feature bit of its own, so the layout below never changes for a client that asks for `ServerGroup`.

## The report

A report has the same layout in a Connect-Ok, right after `serverVersion`, and as the whole body of a [ServerGroup](push.md#servergroup) frame:

| Bytes | Field | Meaning |
|---|---|---|
| 16 | `groupId` | The group's identity as a GUID in RFC 9562 byte order ([GUID](values.md#guid)), never all zero. |
| 8 | `instance` | Eight bytes the server drew at random when it started, only ever compared for equality. |
| 8 | `number` | Signed 64-bit number of the report within `instance`, `1` or more. It rises with each new report. |
| 8 | `epoch` | Signed 64-bit number, never negative, that rises each time another server takes the writes. Two servers never take writes in the same epoch. |
| 16 | `revision` | The version of the server list. Two are compared byte for byte from the first, as unsigned bytes, and the higher list is the newer. No two different lists of a group ever have the same one, not even when the group is set up again under its id. |
| 1 | `flags` | What this server does ([flags of a report](#flags-of-a-report)). |
| 4 | `stalenessMs` | Unsigned 32-bit number of milliseconds this server's data is behind at most, or `4294967295` when it does not know. It holds until the next report. |
| 1 | `reasonLen` | Unsigned 8-bit byte length of `reason`, `0` to `64`. |
| n | `reason` | Why the server takes no writes, a stable code such as `MAINTENANCE`: the capital letters `A` to `Z`, the digits `0` to `9` and `_`, starting with a letter. Empty when it takes writes or gives no reason. |
| 1 | `self` | The index in the list of the server that wrote the report, from `0`, or `255` when it is not in the list. |
| 1 | `writable` | The index of the server it believes takes writes, or `255` when it knows none. |
| 1 | `count` | The number of servers that follow, `0` to `64`. |
| per server | servers | `count` servers, each laid out as the next table shows. |

Each server:

| Bytes | Field | Meaning |
|---|---|---|
| 1 | `idLen` | Unsigned 8-bit byte length of `id`, `1` to `64`. |
| n | `id` | The server's name in the group, strict UTF-8. A client compares it byte for byte and reads nothing else from it. |
| 1 | `hostLen` | Unsigned 8-bit byte length of `host`, `1` to `255`. |
| n | `host` | The host a client connects to, strict UTF-8, an IPv6 address without its brackets ([hosts of a report](#hosts-of-a-report)). |
| 2 | `port` | Unsigned 16-bit port, `1` to `65535`. |
| 1 | `trust` | `1` when `fingerprint` follows, otherwise `0`. |
| 32 if `trust` = 1 | `fingerprint` | The [fingerprint](connection.md#transport) of the certificate that server presents. |

Nothing follows the last server. A report is at most 24,576 bytes. One that keeps every limit above is at most 22,913 bytes, so a client that reads the layout never meets the bound.

Every integer is little-endian ([integers](framing.md#integers-and-byte-order)). The server rounds `stalenessMs` up to 0, 1,000, 2,000, 5,000, 10,000, 30,000, 60,000, 300,000 or 3,600,000, so a server whose data stays fresh has nothing new to say. A client compares the number and does not rely on the steps.

### Flags of a report

| Bit | Name | This server |
|---|---|---|
| `0x01` | Takes writes | Takes writes now. |
| `0x02` | Serves current reads | Answers a [declared read](#declared-reads) with current data. |
| `0x04` | Serves reads within a staleness | Answers a declared read that allows data up to an age. |
| `0x08` | Answers transaction outcomes | Answers [`SHOW TRANSACTION OUTCOME`](../MqlReference/transactions.md#ask-what-became-of-a-transaction). |

Every other bit is zero. `writable` equals `self`, and neither is `255`, exactly when bit `0x01` is set. A server that is not in its own list holds no data for clients: its `self` is `255` and it sets none of the first three bits.

A server that starts, or that left its group, tells of the group with no flag set. A client therefore never takes it for a server without a group.

### Hosts of a report

A host is one a [URL](connection.md#urls) can hold: a host name, an IPv4 address, or an IPv6 address without brackets and without a zone. A host that holds a `:` is an IPv6 address. A host name holds no control character, no [white space](framing.md#white-space) and none of `,`, `/`, `?`, `#`, `@`, `[`, `]`, `%` and `:`.

The ids of one report are distinct, and so are its addresses, a host and its port together. Two hosts are the same when they are equal without regard to ASCII case, or when both are IPv6 addresses that name the same address.

### Example

This report comes from the first of two servers. It takes writes, serves reads and answers outcomes:

| Bytes | Field |
|---|---|
| `00 00 00 00 00 00 40 00 80 00 00 00 00 00 00 01` | `groupId`: `00000000-0000-4000-8000-000000000001` |
| `2A 00 00 00 00 00 00 00` | `instance` |
| `01 00 00 00 00 00 00 00` | `number`: 1 |
| `07 00 00 00 00 00 00 00` | `epoch`: 7 |
| `00` 15 times, then `03` | `revision` |
| `0F` | `flags`: takes writes, serves both kinds of read, answers outcomes |
| `00 00 00 00` | `stalenessMs`: 0 |
| `00` | `reasonLen`: no reason |
| `00` `00` `02` | `self`: 0, `writable`: 0, `count`: 2 |
| `01 61` | `id`: `a` |
| `06 61 2E 74 65 73 74` | `host`: `a.test` |
| `1E 14` `00` | `port`: 5150, `trust`: 0 |
| `01 62` `06 62 2E 74 65 73 74` `1E 14` `00` | server `b` at `b.test`, port 5150, no fingerprint |

The report is 89 bytes long. In a Connect-Ok it follows `serverVersion`. In a ServerGroup frame the length is `5A 00 00 00`, 90 with the opcode, and the opcode `78` precedes it.

### Malformed reports

A client treats a report that breaks any rule of this section as [malformed](framing.md#malformed-frames) and closes the connection. That covers:

- an undefined `flags` bit, a `trust` other than `0` and `1`, a `count` over 64, or a `self` or `writable` that is neither `255` nor below `count`;
- a `groupId` of zero, a `number` below 1, a negative `epoch`, a port of zero, an empty `id` or `host`, or a length over its limit;
- a `reason` outside its alphabet, or a reason beside the bit that says the server takes writes;
- `writable` equal to `self` without that bit, or the bit without it, and any of the first three bits with a `self` of `255`;
- an `id` or an address given twice, or a host no URL can hold;
- a field cut short, bytes after the last server, or text that is not strict UTF-8.

A Connect-Ok with bytes after `serverVersion` on a session that did not ask for `ServerGroup` is malformed too, and so is a ServerGroup frame there.

## When reports arrive

The first report is the one in the Connect-Ok. The server then sends a ServerGroup frame whenever its report changes:

- **Only the newest.** The server holds one unsent report for each connection. A newer one takes its place, so a client that reads slowly misses only reports that were replaced, and never makes the server wait. The server starts at most ten each second on a connection.
- **Between answers.** The server writes a ServerGroup before the first frame of an answer or after its terminal frame, with one exception, the next rule. A client still routes it by its opcode, as every push, since push frames and answers share the stream.
- **A lost right to write comes first.** When a server stops taking writes, its report is written ahead of the next Error, SessionEnded or SessionTerminated on the connection, also when rows of that answer came before. A client that reads a refusal therefore already knows why. The bound of ten each second does not delay such a report.
- **Which is newer.** Of two reports with the same `instance`, the one with the higher `number` is newer. Of two with different ones, the one that arrived later is, unless its `instance` is of an earlier start: a start that another one replaced never comes back. A connection the old process left behind may still hold its last report when the new one has told already. So a client remembers, for each server, the last four `instance` values that another replaced, and ignores their reports. Only a report that names its server as `self` replaces a start, since one that names nobody may come from another server. It replaces every start of that server the client heard of before its own, those that named nobody too. One heard of after its own may run already and tell more soon, so it is not replaced. A client ignores a report that is not newer, whatever group it tells of, which breaks no rule.
- **Until the session changes.** [ResetSession](connection.md#resetsession) changes nothing about reports. Another `Connect` on the connection asks anew: the reports after its Connect-Ok are those of the server that serves the new session.
- **When the group goes away.** A server that told of a group and then has none sends its last report again without flags. It never stops telling in silence.

A server without a report when the client connected may send one later. A client that asked must therefore accept a ServerGroup after a Connect-Ok without a report.

## Who reads it

The server writes a report only to a session whose `Connect` succeeded and asked. A refused `Connect`, a failed TLS handshake and the server's diagnostics endpoint name no server of the group, and neither does a log line at the server's default level. Every signed-in user may read it, on a [server-level connection](connection.md#server-level-connections) too. It holds the addresses the operator gave for clients, and no user, password, key or database name.

In MQL, [`[Mnemic].[Servers]`](../MqlReference/system-collections.md#mnemicservers) returns the same report as rows.

## Declared reads

An [ExecuteMql](requests.md#executemql) with flag `0x20`, *Read*, says that its statement only reads, and how old its data may be. Two fields follow `txId`, or what precedes it:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `maxStalenessMs` | Unsigned 32-bit number of milliseconds the data may be behind, `0` to `3600000`. `0` asks for current data. |
| 8 | `minPosition` | Signed 64-bit position the data must have reached, `0` or more, or `-1` for none ([positions](#positions)). |

- **It must read.** The server refuses a statement that is not a plain read with [`User / INVALID_STATEMENT`](../MqlReference/errors.md#invalid_statement) before it runs. A plain read changes no data, no schema and nothing the session holds: a query, `EXPLAIN` of one without `ANALYZE`, `LIST` or `SHOW`. An `INSERT … RETURNING` is a write. A statement a server plugin adds is a plain read when the plugin declares that it only reads.
- **Not in a transaction.** Inside a transaction, a joined transaction or a migration the server refuses the request with [`User / INVALID_TRANSACTION_STATE`](../MqlReference/errors.md#invalid_transaction_state) before the statement runs. As for any failed query, a transaction stays open, and a migration ends.
- **Not with a named transaction.** A request that sets both `0x10` and `0x20` is malformed, since a read commits nothing.
- **On a server without a group.** All its data is current, so it meets every `maxStalenessMs`. It keeps no positions, so it refuses a `minPosition` other than `-1` with [`User / FEATURE_NOT_SUPPORTED`](../MqlReference/errors.md#feature_not_supported).
- **On a server of a group.** The plugin that provides the group decides whether this server can answer within the bounds, waits until it can, or refuses with a class and code of its own.

A server that predates the flag answers it with [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request).

## Positions

A position is a number of one database of one group that rises with its writes. A server whose data has reached a position shows every write up to it. The server puts two values in the [StatementAnnotations](requests.md#statementannotations) of an answer, an Error's too, when a group is provided and the session asked for `StatementAnnotations`:

| Name | Type | Meaning |
|---|---|---|
| `mnemic.position` | integer | The position of the session's database that covers what this answer shows or wrote. |
| `mnemic.current` | flag | `1` when the position also covers every write that was acknowledged to any client before this answer. |

The two come together or not at all, ahead of the plugins' values. No plugin can set a name in the namespace `mnemic`. A client gives the highest position it read back as `minPosition`, and its read then shows its own writes. Positions of different databases or groups cannot be compared.
