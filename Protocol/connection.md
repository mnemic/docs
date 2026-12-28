# Connection

A client talks to a Mnemic server over one long-lived connection. It opens a TCP connection, usually inside TLS, and sends a `Connect` frame naming the user, the password and the database. Once the server answers with Connect-Ok, the client sends its statements on that connection for as long as it likes, keeping it alive with `Ping` while it has nothing else to send. This page describes the URL a client is given, the transport, the handshake, authentication, resetting a session for reuse, the heartbeat, the server's idle limits, how the server ends a session and how either side closes the connection. The [framing](framing.md) page defines frames and the notation used below. What a session holds and the request options a statement carries are in [sessions](../MqlReference/connecting.md), how an operator manages the server's certificate is in [certificate fingerprints](../security.md#certificate-fingerprints), and what every client does with URLs, certificates and pools is in the [client conventions](../Clients/conventions.md).

## URLs

A client is pointed at a server by a URL, which every client reads by the same grammar:

```
url      = scheme "://" [ userinfo "@" ] address *( "," address ) [ "/" [ database ] ] [ "?" query ]
address  = host [ ":" port ]
userinfo = user [ ":" password ]
query    = param *( "&" param )
param    = "fingerprint=" fingerprint *( "," fingerprint ) / "set." name "=" value
         / "reads=" reads / "staleness=" age / "direct=" ( "true" / "false" ) / "group=" guid
```

| Part | Rule |
|---|---|
| `scheme` | `tcps` for TLS or `tcp` for plain TCP, in any case. |
| `userinfo` | The user name, and after its first `:` the password, which may hold further `:`. Each is percent-decoded, and the user name is never empty. Without it the client takes its credentials another way. |
| `address` | 1 to 64 addresses of servers that hold the same data, separated by commas, none given twice ([several addresses](../Clients/server-groups.md#connect-to-several-servers)). Each has a host and a port of its own. The user, the password, the database and the scheme are the same for all. |
| `host` | A host name or IPv4 address, or an IPv6 address in brackets in any text form of RFC 4291 section 2.2: eight groups, groups compressed with `::`, or six groups and an embedded IPv4 address (`[::1]`, `[2001:db8::1]`, `[::ffff:192.0.2.1]`), without a zone. It holds no `:`, `,`, `/`, `@`, `[`, `]` or `%` outside the brackets and is never empty. A client connects to every address a name resolves to, IPv6 and IPv4, in the order the resolver gives them, until one connects. On a platform whose socket resolves the name and chooses among its addresses itself, such as Cloudflare Workers, the connection that platform opens meets this rule. |
| `port` | 1 to 5 ASCII digits, `0` to `9`, naming 1 to 65535. Without the `:` and the port, the port is 5150. |
| `database` | One path segment, percent-decoded. An empty path or a lone `/` opens a [server-level connection](#server-level-connections). |
| `fingerprint` | On a `tcps` URL alone, a query parameter given at most once, its name in lower case: the [fingerprint](#transport) of the server's certificate, percent-decoded, 64 hexadecimal digits in either case with an optional `:` between two pairs. A client trusts the server by it in place of an authority, and a fingerprint its options give too must name the same bytes ([certificate fingerprints](../Clients/conventions.md#certificate-fingerprints)). A URL of several addresses may give up to 64 different ones, separated by commas after decoding: the server's must be one of them. |
| `reads` | `writable`, `prefer-writable`, `read-only`, `prefer-read-only` or `nearest`, in lower case: which server a declared read goes to. `writable` when left out ([where a read goes](../Clients/server-groups.md#choose-where-reads-go)). |
| `staleness` | How old the data of a declared read may be: 1 to 9 ASCII digits and `ms`, `s`, `m` or `h`, from `1ms` to `1h`. Reads are current when it is left out. |
| `direct` | `true` or `false`, in lower case: whether the client stays on the one address given and follows no group. `false` when left out. `true` is refused on a URL of several addresses. |
| `group` | The only server group the client accepts, a GUID of 32 hexadecimal digits in either case written `8-4-4-4-12`, never all zero. |
| `set.` | On either scheme, up to 64 query parameters whose names begin with `set.` in lower case. Each gives a required [session parameter](#connectwithsessionparameters) the client sends at connect: its name is the percent-decoded text between `set.` and the first `=`, 1 to 127 ASCII letters, digits, `_` and `.`, and its value the percent-decoded text after that `=`, at most 4 096 bytes. A name the client's options give too must have the same value there, required there too ([session parameters at connect](../Clients/conventions.md#session-parameters-at-connect)). |

The values of `reads`, `staleness`, `direct` and `group` are read as written, never percent-decoded.

Percent-decoding reads `%` and two hexadecimal digits, in either case, as one byte and every other character, a `+` among them, as its own UTF-8, and the bytes it gives must be strict UTF-8 ([strict UTF-8](framing.md#strict-utf-8)). The decoded user name, password and database go into the `Connect` frame as they are, and each `set.` name and value into a `ConnectWithSessionParameters`. A raw `@` in the user information, `/` in the database or `%` anywhere is therefore written `%40`, `%2F` and `%25`, a `?` or `#` in any of them `%3F` and `%23`, and a `&` in a `set.` parameter `%26`.

A client refuses these URLs before it opens any connection:

- another scheme, a fragment (`#`), a second path segment (`/shop/x`, and `/shop/` too) or a second `@`;
- user information whose user name is empty (`tcp://:pw@host`, `tcp://@host`);
- a `%` that two hexadecimal digits do not follow, or decoded text that is not strict UTF-8;
- an empty host, or a bracketed host that is no IPv6 address or that names a zone (`[fe80::1%25eth0]`);
- an empty `:port`, or a port outside 1 to 65535;
- a query parameter that is none of `fingerprint`, `reads`, `staleness`, `direct` and `group` and does not begin with `set.`, each in lower case as written (`?timeout=5`, a lone `?`, an empty parameter, `?FINGERPRINT=`, `?SET.x=1`);
- more than 64 addresses, or an address given twice: the same port on hosts that are equal without regard to ASCII case or that are one IPv6 address;
- a `reads`, `staleness`, `direct` or `group` given twice or whose value is none the table allows, and `direct=true` beside several addresses;
- a `fingerprint` parameter given twice, or a fingerprint that is not 64 hexadecimal digits with an optional `:` between two pairs, including an empty one;
- more than one fingerprint on a URL of one address, more than 64, or the same one twice;
- a fingerprint on a `tcp` URL, which has no TLS to check it;
- a `set.` parameter without its `=`, with an empty name, a name over 127 bytes or a value over 4 096 bytes once decoded, two `set.` names that differ only in case or not at all, or more than 64 of them.

The conformance kit's [`urls.json`](conformance.md#urlsjson) holds URLs a client accepts, with the parts it reads, and URLs it refuses, each with the rule it breaks.

| URL | Connects to |
|---|---|
| `tcps://app:s3cret@db.example.com/shop` | `db.example.com`, port 5150, over TLS, database `shop` as user `app` |
| `tcp://app:p%40ss@[::1]:6000/` | `::1`, port 6000, a server-level connection with the password `p@ss` |
| `tcps://app@db.example.com:5150/my%20db` | database `my db` as user `app`, the password given another way |
| `tcps://app:s3cret@localhost/shop?fingerprint=5C8FF8EBC0FDA8176E71306CCD79810780031F5D787BCEA74C5B4549AB9BC3B6` | `localhost`, port 5150, over TLS, trusting the server whose certificate has that fingerprint |
| `tcps://app:s3cret@db1.example.com,db2.example.com:5151,[fd00::3]/shop?reads=prefer-read-only&staleness=5s` | whichever of the three servers answers, then the one that takes writes for a write, and one that only reads for a declared read |
| `tcps://app@db.example.com/shop?set.slow_query_threshold=500ms` | database `shop` as user `app`, the session starting with a `slow_query_threshold` of 500 milliseconds |

## Transport

- **TCP and TLS.** A connection is one TCP stream. A server is configured either for TLS, which it is by default, or for plain TCP, for every connection it accepts. There is no STARTTLS or upgrade within a connection. On a TLS server the client's first bytes are a TLS ClientHello, and the first frame follows the completed handshake. Only TLS 1.2 and TLS 1.3 are accepted. The server bounds the handshake, 10 seconds by default, and closes a connection whose handshake does not complete in time.
- **Port.** The server listens on port 5150 unless its operator chose another, which a [URL](#urls) names.
- **Server certificate.** With `tcps://` and a certificate an authority the client trusts issued, a client validates the chain and the host name as for any TLS service. It sends the URL's host as the server name, except a host that is an IPv4 or IPv6 address, for which it sends no server name (RFC 6066 section 3) and checks the address against the certificate's addresses. A server that runs its own self-signed certificate, the default, is trusted by its fingerprint: the SHA-256 of the DER bytes of the leaf certificate's `tbsCertificate.subjectPublicKeyInfo` as the certificate encodes them (RFC 7469 section 2.4), written as 64 hexadecimal digits. The fingerprint replaces the chain and host-name checks with two that every client makes: the fingerprint of the certificate the server presents equals the one the client was given, in its options or the URL's `fingerprint`, which the operator read from the server's startup log, and the current time lies within that certificate's validity period. The server renews its certificate over the same key, so the fingerprint stays until the operator rotates to a new key or supplies another certificate. The server presents the same certificate whatever server name the client sends.
- **Certificate validity.** A certificate the server makes for itself, at its first start, at a renewal and at a rotation, is valid from five minutes before it was made, so a client whose clock runs up to five minutes behind the server's accepts it. An operator's certificate must be valid when the server starts: one whose validity period has ended, or has not begun, stops the start ([use a certificate of your own](../installation.md#use-a-certificate-of-your-own)). A server that presents an operator's certificate refuses [`ALTER SERVER ROTATE CERTIFICATE`](../MqlReference/maintenance.md#alter-server-rotate-certificate) with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](../MqlReference/errors.md#object_not_in_prerequisite_state): `The server presents a certificate its operator supplied, which ALTER SERVER ROTATE CERTIFICATE does not rekey: the operator replaces it, on the standalone server by replacing the file MNEMIC_TLS_CERT_FILE names and restarting the server.`
- **Revocation.** A client whose platform checks a certificate's revocation without an added dependency checks it online by default, as the .NET client does: a certificate validated through its chain is refused when its revocation is definitive or cannot be determined, and one trusted by its fingerprint only when its revocation is definitive. A client whose platform cannot check revocation without an added dependency checks none, and its guide says so.
- **Mutual TLS.** When the operator configures client-certificate validation, the server requests a client certificate during the handshake and the handshake fails without one the operator's policy accepts.
- **Plain TCP.** A plain-TCP server exists only by its operator's explicit choice, since the password then travels in clear text.
- **Socket options.** The server disables Nagle's algorithm and enables TCP keepalive (first probe after 60 seconds of silence, then every 10 seconds, 5 probes) on every connection. A client should disable Nagle's algorithm too: requests and answers are many small writes, and Nagle's algorithm combined with delayed acknowledgements stalls them.
- **Connection limit.** By default the server serves at most 1 000 sessions at once, and beside them 5 000 [watches](#watches). Three more sessions are kept for `sa`, for when the others are all taken. A `Connect` for which no place is free is answered with an error and its connection is closed ([Connect refusals](#connect-refusals)). As many connections may be signing in at once as the server has places of all kinds. One beyond that is closed as it is accepted, before any TLS handshake, without a frame.

## Connect

A `Connect` (`0x60`) authenticates the connection and binds its session to a database. It is a request like any other: its request identifier comes from the connection's one identifier space, it runs in order behind the requests sent before it, it counts toward the [pending-request budget](requests.md#pending-request-budget), and it cannot be cancelled ([request identifiers](requests.md#request-identifiers)).

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | Unsigned 32-bit request identifier, nonzero. |
| 2 | `protocolVersion` | Unsigned 16-bit protocol version: exactly `1` ([protocol version](#protocol-version)). It decides the layout of every field after it. |
| 2 | `dbNameLen` | Unsigned 16-bit byte length of `dbName`. |
| n | `dbName` | The database name, strict UTF-8. Empty, or only [white space](framing.md#white-space), opens a [server-level connection](#server-level-connections). |
| 2 | `userLen` | Unsigned 16-bit byte length of `user`. |
| n | `user` | The user name, strict UTF-8. |
| 2 | `passwordLen` | Unsigned 16-bit byte length of `password`. |
| n | `password` | The password, strict UTF-8, as the user typed it. |
| 4 | `features` | Optional: unsigned 32-bit set of the [features](#features) the client asks for. A client that asks for none leaves the field out. |

The whole body must fit the 16 383 bytes a frame may carry before a `Connect` has succeeded ([frame size limits](framing.md#frame-size-limits)). A client refuses a larger one itself and sends none of it. It may check before it opens a socket, as it does for a [ConnectWithSessionParameters](#connectwithsessionparameters), or as it builds the frame, once the socket is open, which the .NET client does. A body that ends before its version, or a body of version `1` that does not have exactly this layout, with or without `features`, is answered with an Error classed [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) whose message names the field, and the connection stays open ([malformed frames](framing.md#malformed-frames)). A `Connect` whose request identifier is `0`, or whose body is too short to carry one, closes the connection ([request identifiers](requests.md#request-identifiers)).

The server answers a `Connect` with exactly one frame: Connect-Ok, or an [Error](requests.md#error). A client sends a `Connect` first on a new connection, and until one succeeds the connection serves nothing else ([authentication](#authentication)).

A connection that fails before its `Connect` is answered, whether its TLS handshake fails, a mutual-TLS refusal reaches a TLS 1.3 client only after it wrote its `Connect`, or the stream ends or faults, is a connection failure, and a client reports it as one. A `Connect` has no committed outcome, and the rules for an answer whose outcome is unknown ([cancellation](requests.md#cancellation), [closing](#closing)) cover ExecuteMql only. To try again, a client opens a new connection.

### Connect-Ok

A successful `Connect` is answered with an Ok frame (`0x80`):

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The `Connect`'s request identifier. |
| 4 | `schemaLevel` | Signed 32-bit schema level of the bound database, never negative, and `0` on a server-level connection. When the `Connect` names, byte for byte, the database the connection is already bound to, it is never below a level the connection read for it ([schema levels](push.md#schemachanged)). Later changes arrive as [SchemaChanged](push.md#schemachanged) pushes. |
| 2 | `protocolVersion` | Unsigned 16-bit protocol version: `1`. |
| 2 | `serverVersionLen` | Unsigned 16-bit byte length of `serverVersion`. |
| n | `serverVersion` | The server's release version, strict UTF-8, never empty or only [white space](framing.md#white-space): the release and the source revision it was built from, such as `1.0.0+bdc3c49…`, the same text as the `Version` column of [`[Mnemic].[Version]`](../MqlReference/system-collections.md). It is for diagnostics, never for choosing behaviour. |
| n | `serverGroup` | Only in a session that asked for `ServerGroup` ([features](#features)) on a server that has one: the [report](server-groups.md#the-report) of its server group, to the end of the body. |

Connect-Ok carries no [session state](requests.md#session-state): the session a successful `Connect` opens holds nothing, which is state `0`. A Connect-Ok that ends after `serverVersion`, on a session that asked, says that the server tells of no group. A client must treat a Connect-Ok whose `protocolVersion` is not `1`, or whose layout is not exactly this one, as fatal and close the connection.

### Connect refusals

A refused `Connect` is answered with an Error frame whose session state is that of the session the connection still holds, `0` on a connection that has none. The connection stays open, but for the one case the table names, the session it held before the `Connect` (if any) is untouched, and the client may send another `Connect`, within the [authentication deadline](#authentication) while none has succeeded.

| Class / code | When |
|---|---|
| [`User / PROTOCOL_VERSION_UNSUPPORTED`](../MqlReference/errors.md#protocol_version_unsupported) | `protocolVersion` is not `1`. Checked before any field after it is read, whatever those bytes hold. |
| [`User / AUTHENTICATION_FAILED`](../MqlReference/errors.md#authentication_failed) | The credentials are refused, for whatever reason ([authentication](#authentication)). |
| [`ResourcePressure / RESOURCE_PRESSURE`](../MqlReference/errors.md#resource_pressure) | The server is at its [connection limit](#transport), or at its limit of [watches](#watches). Mostly checked before the credentials. On a connection that has no session the server then closes the connection, after the Error. Nothing is wrong with the server or the credentials: try another server that serves the same, or this one again after a pause. |
| [`User / INSUFFICIENT_PRIVILEGE`](../MqlReference/errors.md#insufficient_privilege) | The database does not exist and the user is not the server administrator, the only user whose `Connect` creates a database ([the session's database](../MqlReference/connecting.md#the-sessions-database)). |
| [`Transient / DATABASE_DROP_IN_PROGRESS`](../MqlReference/errors.md#database_drop_in_progress) | A drop of the named database has not finished removing its files. Retry. |
| [`Transient / MASTER_DATABASE_REOPENING`](../MqlReference/errors.md#master_database_reopening) | A server plugin is reopening the server's own database, which holds its users. Checked before the credentials. Retry on the same connection, which stays open unless the reopen ends its session ([session termination](#session-termination)). |
| [`Internal / MASTER_DATABASE_REOPEN_FAILED`](../MqlReference/errors.md#master_database_reopen_failed) | Such a reopen failed, and the server is stopping. Connect again once it has started again. |
| `StructuralCorruption` with the detector's code | The database's files cannot be opened, for example [`PAGE_CHECKSUM`](../MqlReference/errors.md#page_checksum), or [`DATABASE_FILE_MISSING`](../MqlReference/errors.md#database_file_missing) for a database the server registers whose data file is missing. Every later `Connect` reports the same until the files are repaired or the database is dropped. |
| The refusals of `CREATE DATABASE` | The server administrator names a database that cannot be created ([database management](../MqlReference/databases.md)). |
| [`Cancellation / SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated) | The server is ending the connection's session ([session termination](#session-termination)). A session that asked for it reads [`Transient / SESSION_ENDED`](../MqlReference/errors.md#session_ended) instead when a server plugin ends it ([sessions a server plugin ends](#sessions-a-server-plugin-ends)). |
| [`PluginFault / HOOK_SESSIONROUTER_FAILED`](../MqlReference/errors.md#hook_sessionrouter_failed) | The server plugin that routes sessions failed to decide where the session is served ([routed sessions](#routed-sessions)). |
| [`Transient / SESSION_ROUTE_LOST`](../MqlReference/errors.md#session_route_lost) | The session was routed to another server, which did not answer the `Connect` before the route ended or the deadline passed. Retry. |
| The class and code a server plugin gives | The server plugin that routes sessions refused the `Connect` ([routed sessions](#routed-sessions)). |
| [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) | The body ends before its version, or a body of version `1` is malformed: a field cut short, bytes after the password that are not the 4-byte `features`, a length past the body, or text that is not strict UTF-8. |

The codes are described in [errors](../MqlReference/errors.md).

## ConnectWithSessionParameters

A `ConnectWithSessionParameters` (`0x63`) is a `Connect` that also gives the session parameters the new session starts with, as a PostgreSQL client gives run-time parameters in its startup message. Everything this page says of a `Connect` holds for it: it authenticates, it binds the named database or none, it is answered with [Connect-Ok](#connect-ok) or refused as a `Connect` is ([Connect refusals](#connect-refusals)), and when it succeeds it replaces the session ([rebinding](#rebinding)). Its body is a `Connect`'s, with `features` always present, and then the parameters:

| Bytes | Field | Meaning |
|---|---|---|
| | `requestId` to `password` | As in a [Connect](#connect). |
| 4 | `features` | Unsigned 32-bit set of the [features](#features) the client asks for. Always present: `0` asks for none. |
| 2 | `parameterCount` | Unsigned 16-bit count of the parameters that follow, at most 64. |
| 1 | `flags` | Per parameter. Bit `0x01` marks the parameter optional. No other bit is defined, and each must be clear. |
| 2 | `nameLen` | Per parameter. Unsigned 16-bit byte length of `name`, 1 to 127. |
| n | `name` | The parameter's name, as `SET` names it: `slow_query_threshold`, or a plugin's `<namespace>.<name>` ([session parameters](../MqlReference/maintenance.md#set-show-and-reset)). It holds only ASCII letters, digits, `_` and `.`, the characters of every name a parameter has. Two names that differ only in case are the same parameter. |
| 2 | `valueLen` | Per parameter. Unsigned 16-bit byte length of `value`, at most 4 096. |
| n | `value` | The value, strict UTF-8, as the text between the quotes of a `SET`: `250ms`, not `'250ms'`. |

The parameters may come in any order, and a name may appear once. A client keeps the whole body within 16 383 bytes, as for a `Connect`, since a server reads no more before a `Connect` has succeeded. A body whose parameters break this layout, such as a count over 64, a flag no release defines, an empty name, a name with any other character or a name given twice, is answered with [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) whose message names the parameter's field, for example `ConnectWithSessionParameters.parameters[0].flags`, and never the name, and the connection stays open. A session parameter is never a credential, and a client puts no secret in one: a refusal quotes a value the parameter does not take, as a `SET`'s refusal does.

### The session's baseline

Once the credentials are accepted, and the database a server administrator's `Connect` creates exists, the server checks each value against the database the session binds, as `SET` checks it, or against its own database on a [server-level connection](#server-level-connections). The values it takes are the session's baseline:

- `SHOW` reports each with the `Source` `connect`.
- `SET` overrides one, and `SET <parameter> = DEFAULT`, `RESET <parameter>`, `RESET ALL` and a [ResetSession](#resetsession) return to it.
- The baseline is not a change `SET` made, so it sets no [`Settings` bit](requests.md#session-state).
- A plugin's parameter that only a connect may give, whose `SET` is refused, takes its value here.
- No grant is checked to give a value, but the server checks the values only on a database the user may learn of, one `LIST DATABASE` names to it. On any other it reads none of them, and answers the connect as one that gave none, so the answer tells nothing of what that database loads.

The baseline lasts for the session's life. Another `Connect` replaces it with the values that one gives, none for a `Connect` (`0x60`).

### Session parameter refusals

A parameter marked optional that the server cannot take is skipped, and the session starts without it. One that is not marked refuses the whole connect:

| A parameter that | Required: the connect is refused with | Optional |
|---|---|---|
| Only `SET` gives, as `read_past_damage` | [`User / OBJECT_NOT_IN_PREREQUISITE_STATE`](../MqlReference/errors.md#object_not_in_prerequisite_state), `Session parameter '<name>' is given with SET, not when the session connects.` | Skipped. |
| The database does not have | [`User / UNKNOWN_OBJECT`](../MqlReference/errors.md#unknown_object), `Unknown session parameter '<name>' given at connect.` | Skipped. |
| Does not take the value | [`User / INVALID_VALUE`](../MqlReference/errors.md#invalid_value), with the parameter's reason | Skipped: the parameter keeps its default. |
| Belongs to a plugin that fails while it checks the value | [`PluginFault / SESSION_PARAMETER_PLUGIN_FAILED`](../MqlReference/errors.md#session_parameter_plugin_failed). No health fault is recorded. | Skipped. |

The server logs a skipped parameter at Debug and a plugin's failure at Error, with the name, and for a failure the plugin, never the value or the plugin's exception, whose message can quote it. A refused connect leaves the session the connection held, its values and its open transaction as they were. A database the administrator's `Connect` created stays created.

### Servers without ConnectWithSessionParameters

A server that predates `ConnectWithSessionParameters` answers it with [`User / UNKNOWN_OPCODE`](../MqlReference/errors.md#unknown_opcode) and keeps the connection open. A client sends one only when it is given session parameters, and a `Connect` otherwise, so a client given none works with every server. When the server refuses it so, the client goes on by its parameters:

- Every parameter optional: the client sends a plain `Connect` on the same connection, asking for the same features, with a new request identifier. The session starts without the parameters, as on a server whose database has none of them. A server of 1.0 refuses that `Connect`'s features in turn, and the client sends it again without them ([features](#features)).
- Any parameter required: the connect fails with `UNKNOWN_OPCODE`, since the session cannot start as the client asked.

The client remembers nothing of the refusal, so its next connection gives its parameters again ([client conventions](../Clients/conventions.md#session-parameters-at-connect)).

## Features

A client asks for an answer that protocol version `1` does not give every client by setting its bit in the `Connect`'s `features`. The server answers the session as each bit it knows asks, for the session's whole life, until another `Connect` replaces the session, and ignores a bit it does not know, so a client may ask for more than a server gives. A client that asks for nothing leaves the field out, and its `Connect` is the one every 1.0 client sends, answered as 1.0 answered it.

| Bit | Value | The session reads |
|---|---|---|
| `StatementDrained` | `1` | [`Transient / STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained) for a statement that the database stopped as it drained its statements, at a migration's start, a close of the database, a reopen of the server's own database or a stop of the server, and for each request queued behind it when the server stops. A session that does not ask reads [`Cancellation / CANCELLED`](../MqlReference/errors.md#cancelled) for it, with the message 1.0 gave it. |
| `SessionEnded` | `2` | A [SessionEnded](push.md#sessionended) frame, classed [`Transient / SESSION_ENDED`](../MqlReference/errors.md#session_ended), when a server plugin ends the session ([sessions a server plugin ends](#sessions-a-server-plugin-ends)). A session that does not ask reads the [SessionTerminated](push.md#sessionterminated) frame, `Cancellation / SESSION_TERMINATED`, whose message names the plugin's reason. |
| `LostTransactionRefusal` | `4` | The class and code the cause of a [lost transaction](requests.md#pipelining-and-transactions) names, for each statement of it until the session's `ROLLBACK`. A fenced database's rollback names the class and code its `COMMIT` fails with, such as the pair a server plugin gave, and an idle limit names none. A session that does not ask reads [`User / TX_ABORTED`](../MqlReference/errors.md#tx_aborted) for those statements, with the same message. |
| `StatementAnnotations` | `8` | A [StatementAnnotations](requests.md#statementannotations) frame before the terminal frame of each ExecuteMql answer whose values a server plugin or the server set. A session that does not ask reads its answers without them. |
| `ServerGroup` | `16` | The [report](server-groups.md#the-report) of the server's group at the end of its Connect-Ok, and a [ServerGroup](push.md#servergroup) frame when it changes, where the server has one. A session that does not ask is told of no group. |
| `ServedHere` | `32` | Nothing else. The server serves the session itself and asks no session router ([routed sessions](#routed-sessions)). |

A server of 1.0 reads no `features` and refuses a `Connect` that carries them with [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request), leaving the connection open. A client that asked sends its `Connect` again without the field, with a new request identifier, and its session reads what 1.0 answers. The .NET client asks for every feature it reads and does this.

## Protocol version

The protocol has exactly one version, `1`, and no version negotiation: no minimum and maximum. What a client reads beyond the answers version `1` gives every client it asks for in its `Connect` ([features](#features)). The settings its session starts with it gives in a [ConnectWithSessionParameters](#connectwithsessionparameters), a request of version `1` that a server predating it answers with [`User / UNKNOWN_OPCODE`](../MqlReference/errors.md#unknown_opcode). The `protocolVersion` field follows the request identifier, ahead of every field whose layout it decides, and the server reads it before anything after it: it refuses any value other than `1` with [`User / PROTOCOL_VERSION_UNSUPPORTED`](../MqlReference/errors.md#protocol_version_unsupported), whatever follows the field, even nothing, and leaves the connection open. A client that cannot speak version 1 closes it. Connect-Ok repeats the version, and a client must refuse any other.

## Server-level connections

A `Connect` whose database name is empty, or only [white space](framing.md#white-space), authenticates the user and binds no database. Its Connect-Ok reports schema level `0`, and no SchemaChanged push ever arrives on it. The connection runs the statements that act on the server rather than one database — `LIST DATABASE`, `LIST PLUGINS`, `CREATE DATABASE`, `DROP DATABASE`, `REOPEN DATABASE`, user and role administration, and the server's own health — and answers a statement that needs a database with [`User / NO_DATABASE_SELECTED`](../MqlReference/errors.md#no_database_selected) ([server-level connections](../MqlReference/connecting.md#server-level-connections)).

Its session keeps the session parameters of the server's own database. A [ConnectWithSessionParameters](#connectwithsessionparameters) that names no database checks its values against that database, and `SET`, `SHOW` and `RESET` of them run on the connection whatever the user's grants. Its answers report the [`Settings` bit](requests.md#session-state) while `SET` has changed one, and a [ResetSession](#resetsession) returns them to the values the `Connect` gave. `SET STATEMENT TIMEOUT` still needs a database.

### Watches

A client that follows a [server group](server-groups.md) keeps a connection to each server only to be told of changes. Such a connection is a *watch*. The server knows it by its `Connect`: it names no database, asks for both `ServerGroup` and `ServedHere` in its [`features`](#features), and gives no session parameters. That holds on a server that has no group too.

Watches do not count toward the [connection limit](#transport). They have a limit of their own, by default five for each session of that limit. A watch reads its Connect-Ok and the frames the server pushes, answers and sends pings, and may send another `Connect`. Its first [ExecuteMql](requests.md#executemql) makes it a session like any other, which counts toward the connection limit from then on. When the server is at that limit, the request is answered with [`ResourcePressure / RESOURCE_PRESSURE`](../MqlReference/errors.md#resource_pressure) and the connection stays a watch. The same holds for a `Connect` on it that asks for a session.

## Rebinding

A client may send another `Connect` on a connection whose `Connect` already succeeded, naming the same database, another one or none. Every `Connect` authenticates from its own credentials. When it succeeds it replaces the whole session:

- the old session's own transaction or migration is rolled back, and a transaction it joined is left;
- its subscriptions end without a [SubscriptionEnded](push.md#subscriptionended) frame, and no push for them follows the Connect-Ok;
- its `SET` state is gone, and so are the values its connect gave: the new session starts from the values its own `Connect` gives, none for a `Connect` (`0x60`) ([ConnectWithSessionParameters](#connectwithsessionparameters));
- the new session is bound to the named database, or to none, as the `Connect`'s user.

The Connect-Ok reports the new binding's schema level, and no SchemaChanged push for the old database follows it. A `Connect` naming, byte for byte, the database the connection is bound to binds that database again, whose level is never below one the connection read for it. Any other binding starts its levels anew, so a client binding another database, or none, and then the first again takes the level the last Connect-Ok reports ([SchemaChanged](push.md#schemachanged)).

The subscription identifiers of the new session may repeat identifiers the old session used, so a client must drop every route of the old session when it reads the Connect-Ok, before it reads the next frame. A push naming one of them afterwards reaches nothing. When the `Connect` is refused, the existing session continues unchanged.

## Routed sessions

A server plugin may route the sessions of the server's listener to another server, which then serves them. The client sees no difference in the protocol: it keeps its connection and its frames, and the server relays them.

- **When.** The server asks the plugin at each `Connect` that does not ask for `ServedHere` ([features](#features)), once the user signed in through the server's own users. A refused sign-in is answered as usual and goes nowhere. A user who administers the server, `sa`, is routed only when the operator allows it.
- **The routed `Connect`.** It reaches the other server without its password, with every other field as the client sent it, including its session parameters, which that server checks as it checks those of any `Connect`. The other server's answer, a Connect-Ok or a refusal, reaches the client unchanged, except that a refusal reports the state of the session the connection still holds.
- **What the plugin reads.** The parameters of the namespaces the plugin itself reserves on the server, the same whatever the user may learn of the database the `Connect` names. Other parameters stay unread until the server that binds the session checks them.
- **The session.** Every later frame passes unchanged both ways, except that a Pong from the client is dropped and an opcode the protocol does not define is answered by the server the client reached. The values a [StatementAnnotations](requests.md#statementannotations) carries are those of the other server's plugins, and the server the client reached adds none. The same holds for what a session is told of a [server group](server-groups.md): it is the other server's report. `[Mnemic].[Sessions]` lists the routed session on that server too. Requests pipelined behind the routed `Connect` reach the other server once it answered, in order.
- **A repeated `Connect`.** It signs in on the server the client reached first, and a refused sign-in leaves the session as it was. The plugin then decides again. While the `Connect` waits, a CancelRequest still reaches the other server and a Ping is answered. A `Connect` that would bind the session's own database on another server ends the session with [SessionTerminated](push.md#sessionterminated) once every request is answered, since that database's schema level could be lower there. A server-level session rebinds instead, since its level is always 0. Any other repeated `Connect` rebinds as described in [rebinding](#rebinding).
- **The end.** When the other server ends the session, the client reads that server's SessionTerminated, or its [SessionEnded](push.md#sessionended) when the client's `Connect` asked for it, as the session's last frame. Nothing follows it: a repeated `Connect` it overtakes is not answered and binds nothing, and a request sent behind that `Connect` never runs. When the route ends while no request is unanswered, the server sends its own SessionTerminated and closes the connection. When it ends while a request is unanswered, the server closes the connection without a frame, since the request's outcome is unknown ([closing](#closing)). The server's stop asks the other server to cancel each unanswered statement, and closes the connection without a frame if that server does not answer within the stop's grace. A request refused with [`REQUEST_QUEUE_FULL`](../MqlReference/errors.md#request_queue_full) while a `Connect` routed the session never reaches the other server, so once the requests before it are answered, a session with a transaction or migration open there ends with SessionTerminated.

## Authentication

- **Credentials.** The user name and password travel in the `Connect` frame exactly as entered, and TLS is what protects them. Every `Connect` carries credentials and is authenticated, including a repeated one. An empty user name or password is refused.
- **Failures.** A refused login is answered with [`User / AUTHENTICATION_FAILED`](../MqlReference/errors.md#authentication_failed) and the message `Authentication failed.`, whether the user does not exist, the password is wrong, the account is disabled, a credential is missing or an attempt limit was reached. The answer does not say which. A refused attempt for an unknown or disabled user takes as long as a wrong password.
- **Attempt limits.** The server limits failed attempts per source address and per source address and user name together, with token buckets: by default a burst of 32 failed attempts per address and 8 per address and user name, refilled at one attempt every 2 seconds. Only a failed attempt is charged, so correct credentials are never refused for how many arrive at once, even from a pool opening every connection together. An attempt while a limit is spent is refused at once with [`AUTHENTICATION_FAILED`](../MqlReference/errors.md#authentication_failed), even with a correct password, so a client that keeps failing must wait before it retries.
- **Checks at a time.** At most 4 passwords are checked at a time across the server, by default. A password that passed the user's full check in the last 10 minutes is checked again at a fraction of the cost, unless the server is [set to remember none](../security.md#remembered-password-checks). A `Connect` beyond that waits for its turn, in the order the attempts arrived, which delays its answer but does not refuse it, unless failed attempts spent a limit it is admitted by while it waited. A client that closes the connection meanwhile, with TLS's `close_notify` or without, gives up its turn, so it may give up and try again without making others wait longer. The operator can change all of these ([users and roles](../MqlReference/auth-admin.md#roles-and-per-database-authorization)).
- **A copy of another server's users.** A server plugin may keep the server's users and roles a copy of another server's. Then the server waits once, for at most 5 seconds, before it refuses a sign-in, for the copy to catch up with its source. The attempt is still charged at most once, also when the client leaves while it waits. A waiting attempt counts against the attempt limits, so once twice a limit's burst of attempts wait, later ones are refused at once.
- **Deadline.** A connection must authenticate within the server's authentication deadline, 30 seconds by default, counted from the end of the TLS handshake. Nothing extends it: neither Ping nor a failed `Connect`. When it passes, the server closes the connection without a frame, abandoning a `Connect` it is still checking. The deadline ends at the first `Connect` whose credentials the server accepts, even when that `Connect` is then refused for its database.
- **Before a `Connect` succeeds.** Until a `Connect` is answered with Connect-Ok, a frame is limited to 16 384 bytes ([frame size limits](framing.md#frame-size-limits)), and the server handles one request at a time and takes no other frame while it does. An ExecuteMql is answered with [`User / AUTHENTICATION_REQUIRED`](../MqlReference/errors.md#authentication_required), a CancelRequest closes the connection, a Ping is answered, and a ResetSession is answered with Reset-Ok and resets nothing.

## ResetSession

A `ResetSession` (`0x61`) returns the connection's session to the state a successful `Connect` leaves, without authenticating again, so a pool can hand the connection to another tenant. Its body is the request identifier and nothing else:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | Unsigned 32-bit request identifier, nonzero. The body is exactly these four bytes. |

It is a request: it runs in order behind the requests sent before it, counts toward the pending-request budget, and cannot be cancelled. The reset rolls back the session's transaction (a joined one is left, not ended) or migration, ends its subscriptions without SubscriptionEnded frames, clears what `SET` changed (the statement timeout and every session parameter), and clears a transaction the session lost, which would otherwise refuse the next statement with [`TX_ABORTED`](../MqlReference/errors.md#tx_aborted). Each session parameter returns to the value the session's connect gave, or else its default ([the session's baseline](#the-sessions-baseline)). It keeps the user, the bound database and its SchemaChanged pushes, and the session never reuses a subscription identifier it handed out before the reset. No push for an ended subscription follows the Reset-Ok, and a client drops every route of the session's subscriptions when it reads it. The level the Reset-Ok reports is never below one the connection read before it, and every SchemaChanged after the Reset-Ok is higher than it: a push the server was writing when the reset arrived lands before the Reset-Ok ([SchemaChanged](push.md#schemachanged)).

### Reset-Ok

A successful reset is answered with an Ok frame (`0x80`) of exactly eight bytes:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `requestId` | The `ResetSession`'s request identifier. |
| 4 | `schemaLevel` | Signed 32-bit schema level of the bound database, never negative, and `0` on a server-level connection or before a `Connect`. |

Connect-Ok and Reset-Ok share the opcode. A client tells them apart by the request the identifier names. Their lengths also differ, since a Reset-Ok body is exactly 8 bytes and a Connect-Ok body is at least 13. After a Reset-Ok the session holds nothing, state `0`. A reset that fails is answered with an Error. A client must then not reuse the session and must close the connection at once, sending nothing more on it, and it closes a connection whose reset does not answer in time the same way. A terminated session answers a reset with [`Cancellation / SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated).

## Heartbeat

A Ping (`0x70`) asks the server to prove the connection alive, and the Pong (`0x71`) that answers it does. A Ping's body is:

| Bytes | Field | Meaning |
|---|---|---|
| n | `payload` | Opaque bytes of the client's choosing, any length the frame allows, possibly none. The .NET client sends eight bytes, a monotonic clock reading, to measure the round trip. |

The Pong that answers it has the body:

| Bytes | Field | Meaning |
|---|---|---|
| n | `echo` | The Ping's payload, cut to its first 64 bytes when it is longer. A Pong longer than 64 bytes is malformed, whatever Ping it answers. |

- **Who sends.** Only the client sends Ping. The server never pings, sends a Pong only in answer to a Ping, and ignores a Pong a client sends.
- **Which Ping a Pong answers.** Each Pong answers the oldest Ping of the connection that no Pong answered yet, and its echo is exactly that Ping's payload when the payload is 64 bytes or shorter, and its first 64 bytes otherwise. A Pong when no Ping awaits one, or whose echo differs from those bytes, is malformed.
- **When they are answered.** The server answers every Ping with one Pong, in the order it reads the Pings. It reads Pings while a request runs and while others are queued, so a Pong can arrive before the answers to requests sent ahead of its Ping and between the frames of an answer still streaming. Before a `Connect` succeeds the server reads a Ping only between requests. A Ping is not a request: it has no request identifier and does not count toward the pending-request budget. Since Pongs come in the order of the Pings, a client matches each with the oldest Ping awaiting one, and may put its own counter or clock in the payload.
- **Keeping the connection open.** While no request is queued or running, the server closes a connection on which no complete frame has arrived for longer than its keep-alive timeout, 60 seconds by default, which its operator may change or disable. Any complete frame restarts the timeout, and the time a request is queued or running does not count: a statement may run longer than the timeout. A client must therefore send a frame, a Ping when it has nothing else to send, at least once per keep-alive window while its connection is idle. A client cannot learn the server's timeout over the wire. The .NET client sends a Ping after 20 seconds without sending anything, which suits the default.
- **Health probes.** A client may send a Ping and wait for its Pong to test an idle connection before using it. On a session the server ended, the probe reads the SessionTerminated or SessionEnded frame, or the end of the stream, instead of a Pong.

## Idle limits

The server applies four separate idle limits. It checks them periodically, every quarter of the shortest of its keep-alive, authentication, idle-session and idle-transaction limits (at least 1 second, at most 60), so a limit can take effect up to that long after it passes. A request a session sends after its idle-transaction limit passed finds the transaction rolled back, even before the next check.

| Limit | Default | Restarted by | Not restarted by | When it passes |
|---|---|---|---|---|
| Keep-alive | 60 seconds | Any complete frame, suspended while a request is queued or running | Nothing else | The connection is closed without a frame. |
| Authentication deadline | 30 seconds | Nothing. It ends at the first `Connect` whose credentials are accepted. | Ping, a failed `Connect` | The connection is closed without a frame. |
| Idle session | Off | An ExecuteMql starting or completing, or a `Connect` completing. It is suspended while a request is queued or running, and while the session holds a transaction. | Ping, ResetSession | The connection is closed without a frame. |
| Idle transaction | 5 minutes | A statement of the transaction completing, suspended while one runs | Ping, ResetSession | The transaction is rolled back and the connection stays open. Every later statement is refused with [`TX_ABORTED`](../MqlReference/errors.md#tx_aborted) until `ROLLBACK`, and a `COMMIT` ends it reporting that nothing was committed ([transactions](../MqlReference/transactions.md#a-failed-statement-aborts-the-transaction)). The rollback shows in the next answer's [session state](requests.md#session-state). |

Apart from these limits, the server rolls back a waiting transaction or migration whose `COMMIT` its database would refuse once the database becomes fenced: at once, or, when a statement was running then, as that statement ends, after its answer. The connection stays open as after the idle-transaction limit, except that the `COMMIT` fails with the class and code the fence gives, or, for a transaction a failed statement had already aborted, as that transaction's `COMMIT` would have ([fenced databases](../MqlReference/health.md#read-only-draining-and-fenced-databases)). Until the transaction's idle-transaction limit would have passed, the session counts as holding it, so the idle-session limit closes the connection no sooner than it would have with the transaction still open.

## Session termination

The server ends a session when the database it is bound to is dropped, closed (as `REOPEN DATABASE` closes it) or shut down, when the server itself stops gracefully, which ends every connection's session, server-level and unauthenticated ones included ([database management](../MqlReference/databases.md)), and when the session's client leaves more notifications unread than the server holds for a connection ([unread pushes](push.md#unread-pushes)). When a server plugin reopens the server's own database, the server also ends every session that sent a Connect before the reopen began, including server-level ones. A [routed session](#routed-sessions) ends when its route ends or a repeated `Connect` would bind its database on another server. It then:

1. cancels the request running on the session, which is answered first, with its outcome when it completed and with an error otherwise;
2. runs none of the session's queued requests and reads no further frame. When the server stops, it answers each queued request with [`Transient / STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained), in the order they were sent, if the session asked for `StatementDrained`. Otherwise it answers none of them;
3. writes one [SessionTerminated](push.md#sessionterminated) frame, classed [`Cancellation / SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated), as its last frame;
4. [closes](#closing) the connection.

A session whose running request does not settle within 5 seconds, because the client stopped reading and the server cannot flush, has its connection closed without the notice, and the running request's outcome is then unknown. A routed session whose server does not answer its unanswered requests within 5 seconds of being asked to cancel them is closed the same way. When the server stops or reopens its own database, so does a session whose notice it cannot write within 5 seconds. A request the server refuses while it is ending the session is answered with [`Cancellation / SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated), or, when the server is stopping and the session asked for `StatementDrained`, with [`Transient / STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained).

Every request the notice fails, and every queued one answered before it, is therefore one the session never started, since the one it was running is answered first: nothing of it took effect, and a `COMMIT` the notice fails committed nothing, so a client may run its transaction again on a new connection ([retrying transactions](../Clients/conventions.md#retrying-transactions)).

A client that reads a SessionTerminated must:

- fail every request still awaiting its answer, and every request it would send later, with the notice's class, code and message;
- end every subscription of the session with it;
- stop sending, and never reuse or pool the connection. To continue, it opens a new connection, which binds the database that then holds the name.

### Sessions a server plugin ends

A server plugin can end one session for a reason of its own ([ended sessions](../MqlReference/databases.md#ended-sessions)). The server cancels nothing for it. It waits until the session runs no request and holds no transaction or migration, and then ends the session from step 2 above. So the request the session runs is answered with its own outcome, and a transaction or migration the session holds runs to its `COMMIT` or `ROLLBACK`, with each of its statements answered. A transaction the server rolled back on its own, as an [idle transaction](../configuration.md#idle-transactions) or because its database became fenced, holds the session too: its statements are answered [`User / TX_ABORTED`](../MqlReference/errors.md#tx_aborted) until the client's `ROLLBACK`, so a statement the client sends inside it is never failed as one that did not run.

The plugin gives the end a grace period. When the session has not ended once it passed, the server terminates the session from step 1 above, with the running statement cancelled and the open transaction or migration rolled back, and every session reads the SessionTerminated frame, whatever its `Connect` asked for, with a message that names the plugin's reason and the grace period.

A server plugin may end a [routed session](#routed-sessions) on either server. On the server the client reached, the end waits until the other server has answered every request the route carries, including a `COMMIT`, and its last answer reported no transaction or migration. A transaction that server rolled back on its own reports `Transaction` until the client's `ROLLBACK`, so it holds the end there too.

While the end waits, a request the client sends outside a transaction or migration waits on the server the client reached and never reaches the other server, so a client that keeps requests in flight still ends, and the notice tells it those requests never ran. Requests inside a transaction go on, so it reaches its `COMMIT` or `ROLLBACK`. The server then closes the route and writes the notice that the last `Connect` the other server accepted asked for. Past the grace period, it asks the other server to cancel each unanswered statement, closes the route, so that server rolls the session back, and writes the SessionTerminated frame. A repeated `Connect` while the end waits for a transaction is answered as on one server, and the end follows. On the other server, the session ends as any session does, and its notice reaches the client as the session's last frame. A SessionEnded the other server sends in place of the answer to a routed `Connect` refuses that `Connect` with [`Transient / SESSION_ROUTE_LOST`](../MqlReference/errors.md#session_route_lost).

A session whose `Connect` asked for it ([features](#features)) reads a [SessionEnded](push.md#sessionended) frame in place of the SessionTerminated frame, classed [`Transient / SESSION_ENDED`](../MqlReference/errors.md#session_ended) and carrying the plugin's reason, and a request the server refuses while it ends the session is answered with that class and code. Every other session, and a connection whose `Connect` has not succeeded, reads the SessionTerminated frame, whose message names the reason. A client handles a SessionEnded as it handles a SessionTerminated, with the SessionEnded's class, code and message. Its class says that the requests it fails, none of which ran and none of which was sent inside a transaction, may be sent again on a new connection. A transaction whose `BEGIN` it fails never began, and runs again whole.

## Closing

There is no goodbye frame: either side ends a connection by ending its stream.

- **How the server closes.** Whenever the server ends a connection — after a SessionTerminated or a SessionEnded, when an idle limit or the authentication deadline passes, on a [malformed frame](framing.md#malformed-frames), or when the client's stream ended — it closes gracefully. Once its last frame is written it shuts down its sending direction, so the end of the stream follows that frame. It then reads and discards whatever the client still sends until the client closes its side, resets the connection, or 2 seconds pass, and only then releases the socket. Nothing sent after the server's end is answered. Only a connection closed as it is accepted, because too many are [signing in](#transport), is closed at once.
- **What the client does at the end of the server's stream.** A client must fail every request still awaiting its answer, with the error of the SessionTerminated or SessionEnded frame when one came and otherwise as a request whose outcome is unknown, since a write it carried may have committed. It stops sending and closes its own side promptly, which lets the server release the connection without waiting out its 2 seconds. A client must accept the end of the stream at a frame boundary as the close whether or not a TLS close_notify alert precedes it.
- **How a client closes.** A client closes its connection by closing its side of the stream, after a TLS close_notify when it wishes. The server takes the end of the client's stream as the client leaving, and it detects it even while a request runs: it cancels the running statement, runs none of the queued requests, rolls back the session's own transaction or migration, leaves a transaction it joined, and ends its subscriptions. A client that needs the outcome of what it sent must therefore read every answer before it closes, and must never shut down only its sending direction while it still expects an answer. A client that keeps connections in a pool resets a session with [ResetSession](#resetsession) instead of closing it.
