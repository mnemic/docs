# Framing

A Mnemic connection is one TCP stream, plain or inside TLS, that carries a sequence of frames in each direction. A frame is one message: a length, an opcode that says what kind of message it is, and a body. This page describes how frames are cut from the stream, the integer and text conventions every other protocol page builds on, and which framing mistakes end a connection. What each opcode's body holds is described on the page the [opcode table](#opcodes) links.

## Notation

The protocol pages describe byte layouts in tables with the columns `Bytes`, `Field` and `Meaning`. `Bytes` is the field's width in bytes. `n` names a width that an earlier length field gives, and a width followed by a condition, such as `16 if hasTxId = 1`, names a field that is present only when that condition holds. Fields follow one another with no padding or alignment, in the order the table lists them.

Some pages also write a layout inline in bracket notation, the same notation the rest of the manual uses:

- `[4 requestId][1 sessionState]` is a four-byte field named `requestId` followed by a one-byte field named `sessionState`.
- `[2 msgLen][msg UTF-8]` is a two-byte length followed by that many bytes of UTF-8 text.
- A field written `[16 txId?]` is present only when the marker before it says so.

Every multi-byte integer is little-endian unless its row says otherwise ([integers and byte order](#integers-and-byte-order)).

## Frame header

Every frame, in either direction, has the same five-byte header followed by its body.

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `length` | Signed 32-bit integer: the number of bytes that follow it, including the opcode. It is at least 1 and at most the [frame size limit](#frame-size-limits). |
| 1 | `opcode` | What the frame is ([opcodes](#opcodes)). |
| `length` − 1 | `body` | The opcode's layout. A body may be empty. |

The length counts the opcode byte and the body, never itself: a frame occupies `4 + length` bytes of the stream. A Ping whose body is eight bytes is the thirteen bytes `09 00 00 00 70` followed by its eight body bytes, and a CancelRequest naming request 7 is `05 00 00 00 62 07 00 00 00`.

A receiver cuts frames from the stream in order. TCP and TLS deliver bytes, not frames: one read can hold part of a frame or several frames, so a receiver buffers until it has four length bytes, checks the length at once, and then waits for exactly `length` more bytes. A body is parsed only once it is complete, and every body parser consumes all of its bytes: a body with bytes left over after its last field, or one that ends before a field it declares, is malformed.

## Frame size limits

| Direction | When | Largest `length` |
|---|---|---|
| Client to server | Before a `Connect` has succeeded on the connection | 16 384 |
| Client to server | After a `Connect` has succeeded | 16 777 216 |
| Server to client | Always | 16 777 216 |

The limits count the opcode and the body, as `length` does, so the largest body is one byte smaller: 16 383 bytes before a successful `Connect`, 16 777 215 after it. The server checks a frame's length as soon as its four length bytes arrive, before it reads the opcode or buffers the body: a length below 1 or above the limit in force closes the connection ([malformed frames](#malformed-frames)). A client must never send a frame over the limit in force, and must treat a server frame whose length is below 1 or above 16 777 216 as malformed. A `Connect` therefore must fit 16 383 body bytes, database name, user name and password included ([Connect](connection.md#connect)).

The smaller limit applies until a `Connect` succeeds, that is, until the server answers one with Connect-Ok. Until then the server handles one request at a time and reads no further frame, not even a Ping, while it handles one, so a frame a client sends right behind its first `Connect` is read with the limit that `Connect`'s outcome leaves in force. A client therefore keeps every frame it sends, including a Ping or a request it pipelines behind the `Connect`, within 16 384 bytes until it has read a Connect-Ok.

## Integers and byte order

- **Byte order.** Integers are little-endian two's-complement values, of the width and signedness each layout names. The one exception is a GUID, which travels as the sixteen bytes of RFC 9562 in network byte order, most significant byte first, everywhere it appears: parameters, row values, the transaction identifier in [MqlOk](requests.md#mqlok), keys in [change notifications](push.md#change-notifications) and the plugin identity in [PluginNotification](push.md#pluginnotification) ([GUID](values.md#guid)).
- **Request identifiers.** A request identifier is an unsigned 32-bit integer ([request identifiers](requests.md#request-identifiers)).
- **Counts.** An affected count or a total count is a signed 64-bit integer. A negative value is malformed except where a layout names a sentinel, as `-1` in [ResultEnd](requests.md#resultend).
- **Markers.** A one-byte marker or boolean is exactly `0` or `1`, and any other value is malformed. An enumerated byte, such as an [error class](requests.md#error-classes) or a [session state](requests.md#session-state), accepts only its defined values.
- **Other values.** Floating-point numbers, decimals, dates and the other value types are encoded as [values](values.md) describes.

## Length prefixes

Text and byte strings are written as a length followed by that many bytes. Four kinds of length prefix are used, and each field's layout says which.

| Prefix | Range | Used for |
|---|---|---|
| 1 byte, unsigned | 0 to 255 | A parameter name in [ExecuteMql](requests.md#parameters). An error code in [Error](requests.md#error), [SessionTerminated](push.md#sessionterminated), [SessionEnded](push.md#sessionended) and [SubscriptionEnded](push.md#subscriptionended), which is never empty. The reason in SessionEnded, of 1 to 64 bytes. |
| 2 bytes, unsigned 16-bit | 0 to 65 535 | The database name, user name and password in [Connect](connection.md#connect). The server version in [Connect-Ok](connection.md#connect-ok). Every message (MqlOk, Error, SessionTerminated, SessionEnded, SubscriptionEnded). The subscription identifier, collection names and change type in [change notifications](push.md#change-notifications). The subscription identifier and channel in [PluginNotification](push.md#pluginnotification). The subscription identifier in [SubscriptionEnded](push.md#subscriptionended) and in [MqlOk](requests.md#mqlok). A subscription identifier holds 1 to 255 bytes in every frame that carries one, and any other length is malformed. |
| 2 bytes, signed 16-bit | 0 to 32 767 | Every name and text inside a result schema, such as field names, discriminator names and values, default and expression text and check names ([result schema](result-schema.md#fields)). A negative length is malformed. |
| 4 bytes, signed 32-bit | 0 to 2 147 483 647 | The MQL text in [ExecuteMql](requests.md#executemql). A `STRING` or `BYTES` value ([string](values.md#string), [bytes](values.md#bytes)), including a `STRING` or `BYTES` key in a change notification. The payload of a PluginNotification. A negative length is malformed. |

A length counts bytes, not characters. A length whose bytes run past the end of the body is malformed. The frame size limit bounds every field, whatever its prefix allows.

## Strict UTF-8

Every text field on the wire is UTF-8, written and read strictly. A writer encodes text without a byte-order mark and never substitutes a replacement character: text that holds a lone UTF-16 surrogate, or anything else UTF-8 cannot represent, cannot be sent, and a client must refuse it before it writes the frame rather than send altered text. A reader decodes without substitution: an invalid byte sequence, an overlong encoding, an encoded surrogate (U+D800 to U+DFFF), a code point above U+10FFFF or a sequence cut short by the field's end makes the field, and so the frame, malformed. A leading U+FEFF is an ordinary character of the text, not a byte-order mark.

The server applies the rule to every text field a client sends, and a client applies it to every text field it reads. Neither ever turns undecodable bytes into U+FFFD. `BYTES` fields, a `BYTES` value or a plugin payload, carry raw bytes and are not decoded.

## White space

Where a page calls text blank or only white space, white space is exactly the characters of the Unicode White_Space property: U+0009 to U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029, U+202F, U+205F and U+3000. Nothing else is: not U+001C to U+001F, which some languages' space tests include, and not U+180E, U+200B or U+FEFF. Text that is empty or holds only these characters is blank, and a client tests it with this set exactly, not with its language's own space test, which may add characters or leave some of these out. The white space MQL skips before and between a statement's tokens is narrower, U+0020 and U+0009 to U+000D alone, which is what a reader of statement text skips ([white space in MQL](../MqlReference/syntax.md#white-space)). Which rule each of a client's readers follows is in [client conventions](../Clients/conventions.md#white-space).

## Opcodes

| Opcode | Name | Direction | Described in |
|---|---|---|---|
| `0x60` | Connect | Client to server | [Connection](connection.md#connect) |
| `0x61` | ResetSession | Client to server | [Connection](connection.md#resetsession) |
| `0x62` | CancelRequest | Client to server | [Requests](requests.md#cancellation) |
| `0x63` | ConnectWithSessionParameters | Client to server | [Connection](connection.md#connectwithsessionparameters) |
| `0x70` | Ping | Client to server | [Connection](connection.md#heartbeat) |
| `0xA0` | ExecuteMql | Client to server | [Requests](requests.md#executemql) |
| `0x71` | Pong | Server to client | [Connection](connection.md#heartbeat) |
| `0x72` | ChangeNotification | Server to client | [Push frames](push.md#change-notifications) |
| `0x73` | SchemaChanged | Server to client | [Push frames](push.md#schemachanged) |
| `0x74` | PluginNotification | Server to client | [Push frames](push.md#pluginnotification) |
| `0x75` | SessionTerminated | Server to client | [Push frames](push.md#sessionterminated) |
| `0x76` | SubscriptionEnded | Server to client | [Push frames](push.md#subscriptionended) |
| `0x77` | SessionEnded | Server to client | [Push frames](push.md#sessionended), only to a session that asked for it ([features](connection.md#features)) |
| `0x78` | ServerGroup | Server to client | [Push frames](push.md#servergroup), only to a session that asked for it ([features](connection.md#features)) |
| `0x80` | Ok | Server to client | [Connect-Ok](connection.md#connect-ok) and [Reset-Ok](connection.md#reset-ok) |
| `0x81` | Error | Server to client | [Requests](requests.md#error) |
| `0xA2` | ResultEnd | Server to client | [Requests](requests.md#resultend) |
| `0xA3` | MqlOk | Server to client | [Requests](requests.md#mqlok) |
| `0xA4` | Row | Server to client | [Requests](requests.md#row-frame) |
| `0xA5` | ResultSchema | Server to client | [Requests](requests.md#result-schema-frame) |
| `0xA6` | StatementAnnotations | Server to client | [Requests](requests.md#statementannotations), only to a session that asked for it ([features](connection.md#features)) |

No other opcode is defined. The server sends no Ping and expects no Pong: it ignores a Pong a client sends, and it answers any other opcode it does not take from a client, including one of the server's own opcodes, with an Error classed [`User / UNKNOWN_OPCODE`](../MqlReference/errors.md#unknown_opcode) whose request identifier is the frame's first four body bytes, or 0 when the body is shorter. A client must treat a frame with an opcode outside the server-to-client rows of this table as malformed.

## Routing incoming frames

A client reads every frame the server sends in order and routes it by its opcode before it parses anything else:

| Opcodes | Routed by |
|---|---|
| Ok, Error, ResultSchema, Row, ResultEnd, MqlOk, StatementAnnotations | The request identifier in the body's first four bytes, to the request still awaiting its terminal answer ([answers](requests.md#answers)). |
| ChangeNotification, PluginNotification, SubscriptionEnded | The subscription identifier in the body, to the subscription the `SUBSCRIBE` answer named ([push frames](push.md)). |
| SchemaChanged | The connection's bound database. |
| ServerGroup | The connection's server, whichever database it is bound to ([server groups](server-groups.md)). |
| Pong | The oldest Ping that no Pong answered yet, whose payload it echoes ([heartbeat](connection.md#heartbeat)). |
| SessionTerminated, SessionEnded | The whole connection: every request still unanswered fails with it, and it is the last frame, so a frame after it is malformed ([session termination](connection.md#session-termination)). |

Frames that belong to different requests and pushes interleave on the stream: a push, a Pong, or an Error refusing a later request over the [pending budget](requests.md#pending-request-budget) can arrive between the ResultSchema and Row frames of a request still answering. A client must not assume that one request's frames are contiguous. A correlated frame whose body is shorter than the four bytes of its request identifier is malformed, and so is one whose request identifier names no request awaiting its answer, never sent or already answered.

## End of stream

The stream may end only between frames. A stream that ends inside a frame, after some of its length bytes or before the last byte of its body, is malformed on either side.

The end of the server's stream is the end of the connection: every request still awaiting its answer fails, with the error of the [SessionTerminated](push.md#sessionterminated) or [SessionEnded](push.md#sessionended) frame when one came before the end, and otherwise with an unknown outcome, since a write it carried may have committed. The end of the client's stream is the client leaving: the server never reads a half-closed connection as a request to finish its answers, so a client must not shut down its sending direction while it still expects an answer. What each side does at the end is described in [closing](connection.md#closing).

## Malformed frames

A malformed frame is one that breaks a rule of these pages: a length outside its limit, an opcode or marker outside its defined values, a field that runs past its body or leaves bytes after the last field, text that is not strict UTF-8, or a frame that breaks the [answer grammar](requests.md#answers).

The server closes the connection, without writing an Error first, when the stream itself cannot be trusted, or when a client could not tell which request an answer belongs to:

- a length below 1, or above the [limit](#frame-size-limits) in force;
- a stream that ends inside a frame;
- a Connect, ResetSession or ExecuteMql whose request identifier is `0`, whose body is too short to carry one, or whose identifier names a request on the connection still awaiting its answer ([request identifiers](requests.md#request-identifiers));
- a CancelRequest before a `Connect` has succeeded, one whose body is not exactly four bytes, or one that names the identifier `0` ([cancellation](requests.md#cancellation)).

A frame whose length and opcode are sound but whose body is malformed is a request with invalid contents, and the server answers it instead of closing. A malformed Connect, ConnectWithSessionParameters, ResetSession or ExecuteMql body is answered with an Error classed [`User / MALFORMED_REQUEST`](../MqlReference/errors.md#malformed_request) whose message names the field, an unknown opcode with [`User / UNKNOWN_OPCODE`](../MqlReference/errors.md#unknown_opcode), and the connection keeps serving. A malformed ExecuteMql never runs, so it ends the session's open work as any request the session does not run does ([pipelining and transactions](requests.md#pipelining-and-transactions)).

A client must treat every malformed server frame, including a push, as a fault of the whole connection: it stops reading, fails every request still awaiting its answer, ends every subscription, and closes the connection. Continuing would hand later bytes to the wrong request. A client must apply this rule whether or not anything in the application is waiting for the frame: a malformed push with no callback attached faults the connection all the same ([push frames](push.md#validation)).
