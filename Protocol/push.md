# Push frames

Most frames a server sends answer a request, but a few it sends on its own: a change to documents a subscription watches, a new schema level of the bound database, an event a plugin emitted, a change of the group of servers the server belongs to, the end of a subscription, and the end of the whole session. These push frames share the connection with the answers to requests. This page describes each one byte by byte, the ordering a client can rely on, and how a client validates them. What subscriptions are and how they behave is in [subscriptions](../MqlReference/subscriptions.md), and the [framing](framing.md) page defines frames and the notation used below.

## Delivery

The push frames are ChangeNotification (`0x72`), SchemaChanged (`0x73`), PluginNotification (`0x74`), SubscriptionEnded (`0x76`), SessionTerminated (`0x75`), SessionEnded (`0x77`) and ServerGroup (`0x78`). They carry no request identifier, and a push can arrive between any two frames of the stream, including between the ResultSchema and Row frames of an answer still streaming. A client routes a push by its opcode and its subscription identifier, never by the request it happens to be reading ([routing incoming frames](framing.md#routing-incoming-frames)).

- **Subscription identifiers.** The server assigns each subscription an identifier and names it, with the subscription's [kind](#subscription-kinds), in the [MqlOk](requests.md#mqlok) that answers its `SUBSCRIBE`: strict UTF-8, unique among the subscriptions the session holds. Every frame that carries an identifier, the MqlOk and each push, writes it behind a two-byte length and holds 1 to 255 bytes. An identifier of no bytes or of more than 255 is malformed in every one of them. A client treats it as opaque text and compares it byte for byte, and an MqlOk naming an identifier the client still routes is malformed.
- **First push.** No push of a subscription precedes the MqlOk that answers its `SUBSCRIBE`, and the first can follow it at once. A client must start routing the subscription, with its kind, when it reads that MqlOk, before it reads the next frame.
- **Last push.** No push of a subscription follows the MqlOk that answers its `UNSUBSCRIBE`, its [SubscriptionEnded](#subscriptionended) frame, the Reset-Ok of a [ResetSession](connection.md#resetsession), the Connect-Ok of a [rebinding](connection.md#rebinding) `Connect`, [SessionTerminated](#sessionterminated) or [SessionEnded](#sessionended).
- **Unknown identifiers.** A push whose subscription identifier names no subscription the client routes, one it released, is ignored once it has been validated.
- **Schema levels.** SchemaChanged pushes arrive only on a connection bound to a database, and only after the Connect-Ok that bound it: a SchemaChanged before the first Connect-Ok, or after a Connect-Ok answering a `Connect` that named no database ([server-level connections](connection.md#server-level-connections)), is malformed.
- **Best effort.** A change notification is a live signal that something changed, not a durable log: it carries the document's key, not its contents, and a client that needs the document reads it. A client that reconnects reads again what it may have missed ([subscriptions](../MqlReference/subscriptions.md)).

### Unread pushes

For each connection the server holds the change and plugin notifications it made and could not write while the client read slower than they arrived, or stopped reading, up to 16 777 216 bytes of their bodies, without their opcodes. A notification that would take them past that bound ends the session: the server drops it and every later notification and [terminates the session](connection.md#session-termination). A client that is only slow reads every notification the server held and then the [SessionTerminated](#sessionterminated) notice, as its last frame, saying why. A client that reads nothing has its connection closed once the termination's 5 seconds pass. A client that keeps reading while it holds notifications its application has not read, within a bound of its own, never meets this end ([client conventions](../Clients/conventions.md#subscriptions)).

### Subscription kinds

The MqlOk that answers a `SUBSCRIBE` names the subscription's kind, a byte after its identifier ([MqlOk](requests.md#mqlok)), so a client that sends MQL as written learns which pushes the identifier carries without reading the statement. A push to a routed identifier that its kind does not allow is malformed.

| Byte | Kind | Statement | Pushes it receives |
|---|---|---|---|
| `1` | Change | `SUBSCRIBE TO …` | ChangeNotification without a source. It may end with SubscriptionEnded. |
| `2` | Dependency | `SUBSCRIBE TO DEPENDENCY …` | ChangeNotification with a source. It may end with SubscriptionEnded. |
| `3` | Plugin | `SUBSCRIBE TO PLUGIN … CHANNEL …` | PluginNotification. It ends only with its session or its `UNSUBSCRIBE`. |

## Validation

A client must parse every push completely as it reads it, by the layouts below, before it hands anything to the application, and must treat a malformed push as a fault of the whole connection ([malformed frames](framing.md#malformed-frames)). This holds whether or not anything in the application is waiting for the push: a malformed push on a connection with no callback attached faults it all the same, because the bytes that follow cannot be trusted. A failure of the application's own handling of a well-formed push is the application's, and must not end the connection.

## Change notifications

A ChangeNotification frame (`0x72`) reports one committed change to a document that a change subscription (`SUBSCRIBE TO …`) watches. It carries the document's identity, the kind of change and when it happened, never the document's contents.

| Bytes | Field | Meaning |
|---|---|---|
| 2 | `subscriptionIdLen` | Unsigned 16-bit byte length of `subscriptionId`, `1` to `255` ([delivery](#delivery)). |
| n | `subscriptionId` | The subscription the change reached, strict UTF-8 ([delivery](#delivery)). |
| 2 | `collectionLen` | Unsigned 16-bit byte length of `collection`. |
| n | `collection` | The changed document's collection, strict UTF-8, in its `[Namespace].[Collection]` form as the catalog names it when the push is made. |
| … | `key` | The changed document's primary key ([document keys](#document-keys)). |
| 2 | `changeTypeLen` | Unsigned 16-bit byte length of `changeType`. |
| n | `changeType` | The kind of change, one of the ASCII names of [change types](#change-types). |
| 8 | `timestamp` | Signed 64-bit UTC instant of the commit, or of the temporal boundary that caused the change, as 100-nanosecond ticks since 0001-01-01T00:00:00 UTC, `0` to `3155378975999999999` ([date and time](values.md#date-and-time)). |
| 1 | `hasSource` | `1` when a source follows, otherwise `0`. |
| 2 if `hasSource` = 1 | `sourceCollectionLen` | Unsigned 16-bit byte length of `sourceCollection`. |
| n if `hasSource` = 1 | `sourceCollection` | The collection of the document whose change reached this one, strict UTF-8, as `collection`. |
| … if `hasSource` = 1 | `sourceKey` | That document's primary key ([document keys](#document-keys)). |

A dependency subscription (`SUBSCRIBE TO DEPENDENCY …`) receives a push with a source: `collection` and `key` name its dependent document, and `sourceCollection` and `sourceKey` name the referenced document whose change reached it, whose kind of change `changeType` names. Every push of a dependency subscription carries a source and no push of a change subscription does. A ChangeNotification that disagrees with the [kind](#subscription-kinds) its subscription's MqlOk named, including one naming a plugin subscription, is malformed.

### Document keys

A key travels as a typed value: the [parameter tag](values.md#parameter-tags) of the collection's primary-key type, followed by that tag's encoding of the key, so a client reads the key without knowing the collection's schema. Only the seven primary-key types occur:

| Tag | Primary-key type | Bytes after the tag |
|---|---|---|
| `12` | `INT8` | 1: the signed byte. |
| `13` | `INT16` | 2: little-endian signed 16-bit integer. |
| `2` | `INT32` | 4: little-endian signed 32-bit integer. |
| `3` | `INT64` | 8: little-endian signed 64-bit integer. |
| `6` | `GUID` | 16: the GUID in RFC 9562 byte order ([GUID](values.md#guid)). |
| `1` | `STRING` | 4 + n: a signed 32-bit length, never negative, then n bytes of strict UTF-8, possibly empty ([string](values.md#string)). |
| `8` | `BYTES` | 4 + n: a signed 32-bit length, never negative, then n raw bytes, possibly empty ([bytes](values.md#bytes)). |

Any other tag is malformed, and so is a key cut short or a `STRING` key that is not strict UTF-8.

### Change types

`changeType` is exactly one of these names, matched with case, and any other text is malformed.

| Name | The document |
|---|---|
| `Insert` | Was inserted. |
| `Update` | Was changed in place. |
| `Delete` | Was deleted. |
| `TemporalEnd` | A temporal document's validity was ended. |
| `InsertVersion` | A temporal document received a new version. |
| `VersionActivated` | A temporal document's current version changed because a future version took effect. |
| `VersionExpired` | A temporal document's current version changed because the active version expired. |
| `Seal` | Was sealed. |
| `Unseal` | Was unsealed. |

When each kind is pushed, and how a filter selects the changes a subscription receives, is in [subscriptions](../MqlReference/subscriptions.md) and [temporal collections](../MqlReference/temporal.md).

## SchemaChanged

A SchemaChanged frame (`0x73`) reports that a committed migration raised the schema level of the database the connection is bound to. Its body is exactly four bytes:

| Bytes | Field | Meaning |
|---|---|---|
| 4 | `schemaLevel` | Signed 32-bit new schema level, never negative. |

Every connection bound to the database receives it, including the one whose session committed the migration, in no defined order against that session's own answers. A database's level only rises. Every level a client reads on a connection bound to a database, in a Connect-Ok, a Reset-Ok or a SchemaChanged, is at least the highest it read before it for that database, and each SchemaChanged is higher than all of them. A [Connect-Ok](connection.md#connect-ok) answering a `Connect` that names anything but, byte for byte, the database the connection is bound to starts the levels anew ([rebinding](connection.md#rebinding)). Several migrations in quick succession can arrive as one push of the highest level. A SchemaChanged at or below a level read before it, and a [Reset-Ok](connection.md#reset-ok) or a Connect-Ok of the same database below one, is malformed. A client that keeps schema-dependent state, such as collection layouts it read, refreshes it when the level rises.

## PluginNotification

A PluginNotification frame (`0x74`) carries an event a plugin emitted on a channel a plugin subscription (`SUBSCRIBE TO PLUGIN … CHANNEL …`) watches.

| Bytes | Field | Meaning |
|---|---|---|
| 2 | `subscriptionIdLen` | Unsigned 16-bit byte length of `subscriptionId`, `1` to `255` ([delivery](#delivery)). |
| n | `subscriptionId` | The subscription the event reached, strict UTF-8 ([delivery](#delivery)). |
| 16 | `pluginId` | The emitting plugin's identity as a GUID in RFC 9562 byte order ([GUID](values.md#guid)), the identity `LIST PLUGINS` lists. |
| 2 | `channelLen` | Unsigned 16-bit byte length of `channel`. |
| n | `channel` | The channel the event was emitted on, strict UTF-8, as the subscription named it, with case. |
| 4 | `payloadLen` | Signed 32-bit byte length of `payload`, never negative. |
| n | `payload` | The event's bytes. Their meaning belongs to the plugin, and the server does not interpret or validate them. |

Nothing follows the payload. The envelope is validated like every push, and the payload is not, beyond its length. A PluginNotification naming a change or dependency subscription is malformed ([subscription kinds](#subscription-kinds)).

## SubscriptionEnded

A SubscriptionEnded frame (`0x76`) reports that the server ended a change subscription on its own while the session continues, because a committed drop removed the collection it watches or a relation its filter reads ([a committed drop ends the subscription](../MqlReference/subscriptions.md#a-committed-drop-ends-the-subscription)).

| Bytes | Field | Meaning |
|---|---|---|
| 2 | `subscriptionIdLen` | Unsigned 16-bit byte length of `subscriptionId`, `1` to `255` ([delivery](#delivery)). |
| n | `subscriptionId` | The ended subscription, strict UTF-8 ([delivery](#delivery)). |
| 2 | `messageLen` | Unsigned 16-bit byte length of `message`. |
| n | `message` | Why, for people, strict UTF-8, such as `Subscription 'sub_…' ended: Collection '[Store].[Products]' was dropped.`, cut like an [Error](requests.md#error) message when longer than 65 535 bytes. |
| 1 | `errorClass` | The [error class](requests.md#error-classes): always `0` (`User`). Any other class is malformed. |
| 1 | `codeLen` | Unsigned 8-bit byte length of `code`, never `0`. |
| n | `code` | The stable code, strict UTF-8: always [`COLLECTION_NOT_FOUND`](../MqlReference/errors.md#collection_not_found): the relation the subscription needs is gone. Any other code is malformed. |

The body after the identifier is laid out as an Error's body after its session-state byte. The frame is the subscription's last: the server holds nothing for its identifier afterwards, and a client ends the subscription with the frame's class, code and message and stops routing it. An `UNSUBSCRIBE` of it that crossed the frame is answered after it, with [`User / UNKNOWN_OBJECT`](../MqlReference/errors.md#unknown_object). A SubscriptionEnded for an identifier the client has stopped routing is ignored. Plugin subscriptions end only with their session or their `UNSUBSCRIBE`, never with this frame: a SubscriptionEnded naming one is malformed.

## SessionTerminated

A SessionTerminated frame (`0x75`) is the last frame of a connection whose session the server ended: its database was dropped or closed, the server is stopping, a server plugin reopened the server's own database, or its client left more notifications unread than the server holds ([unread pushes](#unread-pushes)). What the server does around it, and what a client must do when it reads it, is in [session termination](connection.md#session-termination).

| Bytes | Field | Meaning |
|---|---|---|
| 2 | `messageLen` | Unsigned 16-bit byte length of `message`. |
| n | `message` | Why, for people, strict UTF-8, such as `The session was terminated: database 'Shop' was dropped.`, cut like an [Error](requests.md#error) message when longer than 65 535 bytes. |
| 1 | `errorClass` | The [error class](requests.md#error-classes): always `3` (`Cancellation`). Any other class is malformed. |
| 1 | `codeLen` | Unsigned 8-bit byte length of `code`, never `0`. |
| n | `code` | The stable code, strict UTF-8: always [`SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated). Any other code is malformed. |

The body is an Error's body after its session-state byte, without a request identifier or session state, since it belongs to the session rather than to one request. Every subscription of the session ends with it, and no SubscriptionEnded frame precedes it for them. Nothing follows it but the end of the stream, and a frame after it is malformed. A client that stops reading at the notice never reads one.

## SessionEnded

A SessionEnded frame (`0x77`) is the last frame of a connection whose session a server plugin ended for a reason of its own, once the session ran no request and held no transaction or migration, a transaction the server rolled back on its own included ([sessions a server plugin ends](connection.md#sessions-a-server-plugin-ends)). An end the plugin's grace period forced is a SessionTerminated frame instead. The server sends it only to a session whose `Connect` asked for it ([features](connection.md#features)), after that `Connect`'s Connect-Ok. Every other session reads a [SessionTerminated](#sessionterminated) frame for the same end. So a SessionEnded on a connection before a Connect-Ok, or on a session whose `Connect` that succeeded last did not ask for it, is malformed, and faults the connection.

| Bytes | Field | Meaning |
|---|---|---|
| 1 | `reasonLen` | Unsigned 8-bit byte length of `reason`, `1` to `64`. Any other length is malformed. |
| n | `reason` | The plugin's reason, a stable code such as `MAINTENANCE`: the ASCII capital letters `A` to `Z`, the digits `0` to `9` and `_`, starting with a letter. Any other byte is malformed. |
| 2 | `messageLen` | Unsigned 16-bit byte length of `message`. |
| n | `message` | Why, for people, strict UTF-8, such as `The session was ended by the server: MAINTENANCE.`, cut like an [Error](requests.md#error) message when longer than 65 535 bytes. |
| 1 | `errorClass` | The [error class](requests.md#error-classes): always `1` (`Transient`). Any other class is malformed. |
| 1 | `codeLen` | Unsigned 8-bit byte length of `code`, never `0`. |
| n | `code` | The stable code, strict UTF-8: always [`SESSION_ENDED`](../MqlReference/errors.md#session_ended). Any other code is malformed. |

The body after the reason is laid out as an Error's body after its session-state byte. A client handles the frame as it handles a SessionTerminated: every request still unanswered, and every later one, fails with the frame's class, code and message, every subscription of the session ends with it, and a frame after it is malformed. None of the requests it fails ran, and none was sent inside a transaction, so the client may send them again on a new connection.

## ServerGroup

A ServerGroup frame (`0x78`) tells a client that asked what the server now knows of its [server group](server-groups.md): the servers that hold the same data, which one takes writes, and what this server serves. Its body is one [report](server-groups.md#the-report) and nothing else, at most 24,576 bytes.

The server sends it only to a session whose `Connect` asked for `ServerGroup` ([features](connection.md#features)), after that `Connect`'s Connect-Ok, on a [server-level connection](connection.md#server-level-connections) too. A ServerGroup before a Connect-Ok, or on a session whose `Connect` that succeeded last did not ask for it, is malformed, and so is one whose report breaks a rule of its layout ([malformed reports](server-groups.md#malformed-reports)).

The frame ends nothing and answers nothing. When the server writes one, and which of two reports is newer, is in [when reports arrive](server-groups.md#when-reports-arrive).
