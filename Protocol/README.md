# Protocol

A Mnemic client talks to a server over one TCP connection, usually encrypted with TLS. It sends MQL statements and reads their answers as frames: small binary messages, each with a length, a kind and a body. This section specifies that protocol byte for byte, for anyone writing a client in a language the shipped clients do not cover. An application that uses one of the [clients](../Clients/README.md) never needs it.

Everything a client can do is a statement in [MQL](../MqlReference/README.md). The protocol only carries statements, their parameters and their answers, so a client that implements these pages can do everything any other client does.

## Pages

Read them in this order, since each builds on the ones before it.

- [Framing](framing.md): how bytes become frames, the opcodes, the length prefixes and strict UTF-8, and which faults close a connection.
- [Connection](connection.md): TLS, the `Connect` handshake and its exact protocol version, authentication, `ResetSession`, the heartbeat, idle limits, session termination and closing.
- [Requests](requests.md): the `ExecuteMql` frame and its options and parameters, pipelining, the answers a request gets (`ResultEnd`, `MqlOk`, `Error`), the session-state byte and cancellation.
- [Values](values.md): how each MQL type is encoded, in a parameter and in a row, and the parameter tags.
- [Rows](rows.md): the row documents of a query result, with their nested objects, arrays, envelopes and pinned references.
- [Result schema](result-schema.md): the description of a result's columns that comes before its rows.
- [Push frames](push.md): the frames a server sends without a request, such as change notifications.
- [Server groups](server-groups.md): what a server that shares its data with others tells a client that asks, the flag that declares a read, and positions.
- [Conformance kit](conformance.md): vectors and session scenarios a client tests its encoding, decoding, answers and sessions against.

## A session in brief

A client opens a connection, with TLS unless the server was set up for plain TCP, and sends `Connect` with the database, the user, the password and protocol version `1`. The server answers `Ok` with the database's schema level, or `Error`. The client then sends `ExecuteMql` requests, each with an identifier of its choosing, and may send several before the first is answered. The server runs them one at a time, in order, and answers each with a result schema, its rows and a `ResultEnd`, or with one `MqlOk` or `Error`. Between those answers it can push change notifications and other frames the session subscribed to. A client keeps the connection alive with `Ping` when it has nothing else to send, can cancel a request with `CancelRequest`, and returns a connection to a pool after `ResetSession`. The server ends a session with `SessionTerminated` when it closes it on its own, or with `SessionEnded` when a server plugin ends it and the client asked for that frame.

## What a client implements

- Framing, with the size limits before and after `Connect` ([framing](framing.md)).
- The handshake, and a refusal of anything but protocol version `1` ([connection](connection.md#protocol-version)).
- Request identifiers that are nonzero and never reused on a connection, and the pending-request budget ([requests](requests.md#pending-request-budget)).
- The answer grammar of each request, and the rules that fault a connection on a frame out of place ([requests](requests.md#answers)).
- The session-state byte of every answer, which tells a pool whether a connection needs `ResetSession` before reuse ([requests](requests.md#session-state)).
- Cancellation, with the rule that a write which completed is reported, not cancelled ([requests](requests.md#cancellation)).
- The parameter encodings and the decoding of result schemas and rows ([values](values.md), [result schema](result-schema.md), [rows](rows.md)).
- The push frames, routed by subscription identifier, which can arrive between another request's rows ([push frames](push.md)).
- The heartbeat and the idle limits ([connection](connection.md#heartbeat)).

Every part of the protocol is mandatory, and a connection does not negotiate versions ([compatibility](../compatibility.md)). A client asks in its `Connect` for the answers it reads beyond those every client gets ([features](connection.md#features)). A client checks itself against the [conformance kit](conformance.md), which the reference implementation generates whenever the protocol changes.

Beyond the bytes, a client behaves as every other client does, by the [client conventions](../Clients/conventions.md): the URLs and fingerprints it reads, the defaults it starts from, the failures it retries, what its pool promises and the names of its telemetry.
