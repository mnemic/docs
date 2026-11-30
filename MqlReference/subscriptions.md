# Subscriptions

Have the server tell you when the documents you watch change, with `SUBSCRIBE`, and stop it with `UNSUBSCRIBE`.

A notification is a signal, not a log. It names the document that changed, how it changed and when, but not the document's contents, so read the document when you need them. The server delivers notifications while the connection lasts: after a lost connection, subscribe again on a new one and read again what you may have missed. The examples run in order on the [sample database](sample-database.md).

Each client's way to subscribe and read notifications: [.NET](../Clients/DotNet/subscriptions.md), [TypeScript](../Clients/TypeScript/subscriptions.md), [Python](../Clients/Python/subscriptions.md), [Go](../Clients/Go/subscriptions.md), [Java](../Clients/Java/subscriptions.md), [Rust](../Clients/Rust/subscriptions.md), [PHP](../Clients/PHP/subscriptions.md).

<a id="syntax-10-subscriptions"></a>

## SUBSCRIBE

`SUBSCRIBE TO` watches a collection, or the documents of it that a condition matches:

```
SUBSCRIBE TO <collection> [WHERE <condition>]
```

```sql
-- Every change to the collection
SUBSCRIBE TO [Shop].[Products];

-- Changes to one document, named by its primary key
SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = 'ELE-2001';

-- Changes to products whose stock is low, before or after the change
SUBSCRIBE TO [Shop].[Products] WHERE [Stock] < 5;

-- Changes to products that have a review of three stars or fewer
SUBSCRIBE TO [Shop].[Products]
WHERE [Sku] IN (FROM [Shop].[Reviews] WHERE [Stars] <= 3 SELECT [Sku]);
```

The answer to each `SUBSCRIBE` names the subscription ([MqlOk](../Protocol/requests.md#mqlok)), and the first notification can follow it at once. This write reaches three of the four subscriptions:

```sql
UPDATE [Shop].[Products] SET ([Stock]: 3) WHERE [Sku] = 'CMP-1101';
```

| Subscription | What it receives |
|---|---|
| Every change | `Update` of `[Shop].[Products]` `'CMP-1101'`, at the commit's instant |
| `[Sku] = 'ELE-2001'` | Nothing |
| `[Stock] < 5` | `Update` of `'CMP-1101'`: the stock after the change matches |
| A low review | `Update` of `'CMP-1101'`: it has a three-star review |

Each notification names the collection, the document's primary key, the kind of change and its instant ([change notifications](../Protocol/push.md#change-notifications)). The kinds are `Insert`, `Update`, `Delete`, `TemporalEnd`, `InsertVersion`, `VersionActivated`, `VersionExpired`, `Seal` and `Unseal` ([change types](../Protocol/push.md#change-types)).

<a id="pitfall-subscription-filters-match-either-document-image"></a>

### Rules

- **A filter matches the document before or after the change.** One change is sent once when either image matches, so an update that takes a document out of the filter, a delete, a seal and a temporal version's start or end all reach it. A missing image matches nothing.
- **A filter is an ordinary condition.** Comparisons, `AND`, `OR`, `NOT`, `IN`, `LIKE`, scalar functions, nested fields, array predicates and `MATCH` work, and so do `IN`, `EXISTS`, `NOT EXISTS` and scalar subqueries, which read collections, materialized views and plain views. A subquery refers to the changed document by its collection's qualified name.
- **A change to a collection that only the filter's subquery reads sends nothing.** Changing a review notifies no product subscription, even when the product starts or stops matching.
- **What the filter reads is fixed when you subscribe.** Its parameters and functions are bound at registration, and `NOW` is each change's instant. A value of another type compares as it does in a query: an `INT8` field holding -56 equals the literal 200.
- **A filter of one primary-key equality watches that document alone.** The literal names the document a query's `WHERE [Sku] = <literal>` finds, and a parameter must fit the key's type as a query's must. A key that does not fit fails with [`INVALID_VALUE`](errors.md#invalid_value), and a parameter of a type no key has with [`TYPE_MISMATCH`](errors.md#type_mismatch). A `STRING` key compares without regard to case, a `BYTES` key's literal is Base64, and empty keys of both are valid. The key travels in each notification as its declared type ([document keys](../Protocol/push.md#document-keys)).
- **A subscription follows its collection, not the name.** After `ALTER COLLECTION … RENAME TO` or a namespace rename, it still receives the collection's changes, and each notification names the collection as the catalog does when it is sent. A subscription to a materialized view follows each generation its `REFRESH` or `ALTER` publishes. A collection created later under a name the filter reads is never read.
- **A migration's writes are sent once `COMMIT MIGRATION` has published them**, and name their collections as the migration left them. The new schema level reaches every connection bound to the database as a [`SchemaChanged`](../Protocol/push.md#schemachanged) notification, without a subscription ([migrations](migrations.md#rules)).
- **A temporal boundary is checked when it is due.** `VersionActivated` is sent only when a version still begins at the scheduled instant, and `VersionExpired` only when the document is not valid at the instant its version ended, so a cancelled or rescheduled version sends nothing.
- **Subscribing needs `Read` on the collection**, or it fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege), and every read gate a plugin registers must allow the read before the subscription exists. A collection-wide subscription is a scan to a gate, a filter is classified as a query's `WHERE` is, and a dependency subscription is a point read. A refusal creates nothing.
- **A subscription needs a server connection.** An embedded session refuses `SUBSCRIBE TO` a collection, `SUBSCRIBE TO DEPENDENCY`, `SUBSCRIBE TO PLUGIN` and `UNSUBSCRIBE` with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) (`SUBSCRIBE requires a server connection context. Use the TCP server protocol.`, and `SUBSCRIBE TO PLUGIN` or `UNSUBSCRIBE` in place of `SUBSCRIBE` for those), and an embedded database subscribes through its client's own calls ([.NET subscriptions](../Clients/DotNet/subscriptions.md)).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | The collection does not exist (`Cannot SUBSCRIBE to '[Shop].[Basket]': collection does not exist.`). | Subscribe to a collection that exists. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A key, as a literal or a parameter, does not fit the primary key's type. | Write the key as the collection declares it. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | A parameter is not bound, or is NULL. | Bind it. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A parameter does not fit the field it is compared with. | Bind a value of the field's type. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The user lacks `Read` on the collection. A plugin's read gate that refuses the read fails it with its own code. | Grant `Read`, or subscribe as a user who has it. |
| [`TX_ABORTED`](errors.md#tx_aborted) | The session's transaction is abort-only. | `ROLLBACK` first ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The session is an embedded engine's, which has no connection to push to. | Subscribe through the client's own calls. |
| [`ENGINE_QUARANTINED`](errors.md#engine_quarantined) | The database is quarantined. | Read `[Mnemic].[Health]`, and subscribe again once a resume or a reopen clears the fault ([health](health.md)). |

### Details

- A filter whose subqueries read other relations evaluates each change in a serializable transaction of its own, apart from any transaction of the subscriber. It reads what was committed, and runs again when a concurrent change touches what it read, at most three times in all. Each run again counts in the server's retries in [`[Mnemic].[Metrics]`](system-collections.md#virtual-collections).
- A plain view in a filter is expanded when each change is evaluated, so the filter follows an `ALTER VIEW` and a rename of the view or its sources. A migration that publishes while a change is evaluated makes the server evaluate it again under the new catalog. A relation the migration dropped fails the evaluation as a missing collection, and its drop ends the subscription with `COLLECTION_NOT_FOUND` ([a committed drop ends the subscription](#a-committed-drop-ends-the-subscription)).
- Each subscription holds at most 64 changes waiting for their filter, and their images within the server's in-memory query budget, 64 MiB by default ([limits](../configuration.md#limits-and-background-work)). A change past either bound, a filter that keeps meeting concurrent changes and a filter that fails are dropped for that subscription alone, and the subscription stays.
- A filter's work is the server's, not a statement of the session: `[Mnemic].[ActiveQueries]` does not list it, and no statement timeout applies.
- Registration checks the filter's fields and subqueries without reading rows, and validates, resolves and registers the filter against one catalog. So a collection dropped and created again under its name meanwhile is never watched by a filter checked against the old one.
- A change keeps the schema it was written with, so a notification sent after a migration reads a removed field as NULL, also within nested objects and array elements.
- A quarantined database refuses `SUBSCRIBE`, of a plugin channel too, with [`ENGINE_QUARANTINED`](errors.md#engine_quarantined), even when it still serves reads ([what a quarantine refuses](health.md#what-a-quarantine-refuses)). `UNSUBSCRIBE` still runs.

## SUBSCRIBE TO DEPENDENCY

`SUBSCRIBE TO DEPENDENCY` watches the documents one document references, and sends a notification when one of them changes, not when the named document does:

```
SUBSCRIBE TO DEPENDENCY <collection> WHERE <primary key> = { <literal> | @<parameter> }
```

```sql
-- A review's product: a change to ELE-2001 reaches this subscription
SUBSCRIBE TO DEPENDENCY [Shop].[Reviews]
WHERE [Id] = '40000000-0000-4000-8000-000000000001';
```

- The references it follows are foreign keys, pinned foreign keys and arrays of references.
- Each notification names the dependent document, the review, and the source: the referenced document that changed, with its own collection and key ([change notifications](../Protocol/push.md#change-notifications)).
- The `WHERE` is required and is one equality on the primary key, with the rules of a one-document subscription above. Without it the statement fails with [`SYNTAX_ERROR`](errors.md#syntax_error) (`SUBSCRIBE TO DEPENDENCY requires exactly one document ID in its WHERE clause.`), and so does a second predicate after `AND` or `OR`.
- An equality on a field other than the primary key fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) (`SUBSCRIBE document filters must target primary-key field 'Id' on '[Shop].[Reviews]', not 'Sku'.`).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The `WHERE` is missing, holds a second predicate, or compares with something other than a literal or a parameter. | Write one `[<primary key>] = <literal>`, or `= @<parameter>`. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The equality names a field other than the primary key, or the session is an embedded engine's. | Name the primary key, and subscribe over a server connection. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The key does not fit the primary key's type (`Document identifier 'not-a-guid' is not valid for primary-key field 'Id' of type GUID on '[Shop].[Reviews]'.`), or a number is a fraction (`SUBSCRIBE WHERE clause numeric value must be an integer.`). | Write the key as the collection declares it. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | The key's parameter is not bound, or is NULL (`Parameter '@id' was not provided.`). | Bind it. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The key's parameter holds a type no key has. | Bind text, a `GUID` or an integer, as the key declares. |
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | The collection does not exist. | Subscribe to a collection that exists. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The user lacks `Read` on the collection. | Grant `Read`, or subscribe as a user who has it. |
| [`TX_ABORTED`](errors.md#tx_aborted) | The session's transaction is abort-only. | `ROLLBACK` first ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). |
| [`ENGINE_QUARANTINED`](errors.md#engine_quarantined) | The database is quarantined. | Subscribe again once a resume or a reopen clears the fault ([health](health.md)). |

<a id="plugin-emitted-notifications"></a>

## SUBSCRIBE TO PLUGIN

`SUBSCRIBE TO PLUGIN` receives the events a plugin emits on one channel, the plugin named by the identity `LIST PLUGINS` lists:

```
SUBSCRIBE TO PLUGIN { '<plugin id>' | @<parameter> } CHANNEL { '<channel>' | @<parameter> }
```

```sql
SUBSCRIBE TO PLUGIN '0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30' CHANNEL 'task_ready';
```

- Each event arrives as a [`PluginNotification`](../Protocol/push.md#pluginnotification) holding the plugin's identity, the channel and the plugin's own bytes, which the server does not read.
- The plugin is a UUID, as a literal that reads as one or a `GUID` parameter other than the empty one. The channel is text that is not empty or white space, and its case counts.
- The pair is fixed when you subscribe, so running the statement again with other parameters makes another subscription.
- Subscribing needs `Read`, or it fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege). Only a plugin emits on its channels, so a subscriber sees only the events the plugin chose to send.
- A plugin subscription ends only with its `UNSUBSCRIBE` or its session.
- A refused pair registers nothing.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The session is an embedded engine's (`SUBSCRIBE TO PLUGIN requires a server connection context. Use the TCP server protocol.`). | Subscribe over a server connection. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The plugin literal does not read as a UUID (`SUBSCRIBE TO PLUGIN names the plugin by the UUID LIST PLUGINS lists; got 'nope' at position <n>.`), the plugin is the empty UUID, the channel is empty or white space, or a parameter is NULL. | Name the plugin by the identity `LIST PLUGINS` lists, and the channel by its text. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The plugin's parameter is not a `GUID`, as text holding the identity is not, or the channel's parameter is not text. | Bind the plugin as a `GUID` and the channel as text. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | A parameter is not bound. | Bind it. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The user lacks `Read`. | Grant `Read`, or subscribe as a user who has it. |
| [`TX_ABORTED`](errors.md#tx_aborted) | The session's transaction is abort-only. | `ROLLBACK` first ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). |
| [`ENGINE_QUARANTINED`](errors.md#engine_quarantined) | The database is quarantined. | Subscribe again once a resume or a reopen clears the fault ([health](health.md)). |

Each client's way to subscribe to a channel: [.NET](../Clients/DotNet/subscriptions.md#plugin-channels), [TypeScript](../Clients/TypeScript/subscriptions.md#plugin-channels), [Python](../Clients/Python/subscriptions.md#plugin-channels), [Go](../Clients/Go/subscriptions.md#plugin-channels), [Java](../Clients/Java/subscriptions.md#plugin-channels), [Rust](../Clients/Rust/subscriptions.md#plugin-channels), [PHP](../Clients/PHP/subscriptions.md#plugin-channels).

## UNSUBSCRIBE

`UNSUBSCRIBE` ends one of the session's subscriptions, named by the identifier its `SUBSCRIBE` answered with:

```
UNSUBSCRIBE { '<subscription id>' | @<parameter> }
```

The session's first subscription is `sub_0000000000000001`:

```sql
UNSUBSCRIBE 'sub_0000000000000001';
```

An identifier the session does not hold, such as one it already ended, fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) (`Subscription 'sub_0000000000000001' not found.`):

```sql
-- fails with UNKNOWN_OBJECT
UNSUBSCRIBE 'sub_0000000000000001';
```

- No notification of a subscription follows the answer to its `UNSUBSCRIBE`.
- `UNSUBSCRIBE` needs `Read`, as `SUBSCRIBE` does, and runs on a quarantined database too.
- Identifiers count up within a session and never repeat there, also across a `ResetSession`. A rebinding `Connect` opens a new session, which counts from `sub_0000000000000001` again ([rebinding](../Protocol/connection.md#rebinding)).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | The session holds no subscription by the identifier, as after its end (`Subscription 'sub_0000000000000001' not found.`). | Name an identifier a `SUBSCRIBE` of this session answered with. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The identifier is missing, or is neither quoted text nor a parameter (`Expected subscription id string or @parameter after UNSUBSCRIBE but found '42' (NumberLiteral) at position <n>.`). | Quote the identifier, or bind it. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The parameter holds a value no identifier is, such as a `BOOL`. | Bind the identifier as text. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | The parameter is not bound, or is NULL. | Bind it. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The user lacks `Read`. | Unsubscribe as a user who has it. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The session is an embedded engine's (`UNSUBSCRIBE requires a server connection context. Use the TCP server protocol.`). | End an embedded subscription through the client's own calls. |

## How a subscription ends

| End | What the client reads |
|---|---|
| Its `UNSUBSCRIBE` | The answer, and no notification after it. |
| A committed drop of its collection, or of a relation its filter reads | A [`SubscriptionEnded`](../Protocol/push.md#subscriptionended) notification with `COLLECTION_NOT_FOUND`, its last ([a committed drop ends the subscription](#a-committed-drop-ends-the-subscription)). |
| The end of its session: a dropped or closed database, a server that stops, or a client that reads too slowly | A [`SessionTerminated`](../Protocol/push.md#sessionterminated) notice, which ends every subscription of the session. |
| A `ResetSession` or a rebinding `Connect` | The answer to it, with no notification after it for the session's subscriptions ([ResetSession](../Protocol/connection.md#resetsession)). |

A client hands the application every notification that arrived before an end the server or the session made, and then the end's error, while an end the application asked for raises none ([client conventions](../Clients/conventions.md#subscriptions)).

### A committed drop ends the subscription

When a drop commits that removes the subscribed collection, or a collection, materialized view or plain view its filter reads, the server ends the subscription itself:

- It sends one `SubscriptionEnded` notification, class `User`, code [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found), whose message names the dropped relation: `Subscription 'sub_…' ended: Collection '[Shop].[Products]' was dropped.`, or `… Collection '[Shop].[Reviews]', which the subscription's filter reads, was dropped.`, and `View '…'` or `Materialized view '…'` for a view.
- No notification of that subscription follows, and a collection created later under the name never reaches it. An `UNSUBSCRIBE` of it fails with `UNKNOWN_OBJECT`, since the server keeps no record of ended subscriptions, and one sent before the end arrived is answered after it.
- The drop's own rows send no `Delete`: the end stands for their removal. Every change committed before the drop still reaches the subscription before its end, and the changes still waiting for a relational filter are dropped, as `UNSUBSCRIBE` drops them.
- A drop that does not commit, such as one in an aborted migration, ends nothing. A rename, a namespace rename and a materialized view's `REFRESH` or `ALTER` never end a subscription.
- A view's sources cannot be dropped while it reads them, so only the view's own drop, or a `CASCADE` drop that takes it along, ends a subscription whose filter reads it.
- An embedded engine ends its subscriptions the same way, without the notification, and closing it ends every subscription still live.

## Common mistakes

### A subscriber that falls behind ends its session

The server holds up to 16 MiB of notifications a connection has not read. A client that reads more slowly than notifications arrive, such as one that handles each notification on the connection's reader and takes too long, passes the bound, and the server ends the session. The client then reads the notifications the server held, and [`SESSION_TERMINATED`](errors.md#session_terminated), and every subscription of the session ends with it ([unread pushes](../Protocol/push.md#unread-pushes)). Hand each notification on, do its work elsewhere, and subscribe again on a new connection after such an end.

### Reading notifications as the history of changes

A notification can be lost with its connection, and several changes to a document can come between two reads of it. Treat a notification as a reason to read the document again, and after a reconnect, read again everything you show.

### Expecting a dependency subscription to report the named document

`SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE [Id] = …` reports changes to the product the review references, not to the review. Subscribe to the review with `SUBSCRIBE TO [Shop].[Reviews] WHERE [Id] = …` as well, to hear about both.

<a id="pitfall-plugin-channel-subscription-parameters-must-be-strings"></a>

### Binding the plugin's identity as text

`SUBSCRIBE TO PLUGIN @pluginId CHANNEL @channel` takes a `GUID` for the plugin and text for the channel. A plugin identity bound as text fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before anything is registered, so bind the identity `LIST PLUGINS` lists as a `GUID` ([SUBSCRIBE TO PLUGIN](#subscribe-to-plugin)).

## See also

- [Push frames](../Protocol/push.md) — every notification byte by byte, and the order a client can rely on
- [Subscriptions in the client conventions](../Clients/conventions.md#subscriptions) — what every client does with notifications and ends
- [Sessions](connecting.md#when-the-server-ends-a-session) — when the server ends a session
- [Recipes](examples.md#live-dashboard-wiring) — a live dashboard and a detail pane
