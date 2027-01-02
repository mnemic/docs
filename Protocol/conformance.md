# Conformance kit

The conformance kit is a set of files a client in any language tests itself against. Each file holds bytes or text that the reference implementation writes or reads, with what they mean. With it a client checks that it encodes the same bytes, decodes the same values, reaches the same outcomes in a session, reads connection URLs the same way, writes and reads bracketed names in MQL text the same way, and takes the same fingerprint from a server's certificate. The kit is the `Protocol/Conformance/` folder of the manual's repository, beside this page, and changes together with the protocol. Whenever an encoding or what a server answers changes, the kit changes in the same commit, so a client tested against a commit of the manual is tested against exactly the protocol that commit describes.

| File | What it holds | How a client uses it |
|---|---|---|
| `parameters.json` | One vector per parameter tag and edge value: the value, its tag and its bytes. | Encode each value and compare the tag and bytes. Decode each tag and bytes and compare the value. |
| `frames.json` | Every frame except the result schema and row frames, with its decoded fields, and payloads a client must reject. | Build each client frame and compare its bytes. Parse each server frame and compare its fields. Feed each malformed payload to its parser and expect a protocol fault. |
| `results.json` | Statements a server answered, with the result schema payload, the row documents and the end of each answer, and what they decode to, and result schemas and rows a client must reject. | Decode the bytes and compare the schema and rows offline. Run the setup and each statement against a server and compare what comes back. Feed each malformed schema and row to the decoders and expect a protocol fault. |
| `sessions.json` | Session scenarios: the frames a client sends and receives on its connections, step by step, and the outcome a client reaches after each step, both for what a server answers and for server frames a client must fault on or route around. | Replay each scenario against the client's protocol core, comparing the frames it writes and the outcomes it reports. Replay the server scenarios against a live server and compare what it answers. |
| `urls.json` | Connection URLs a client accepts, with the parts it reads from each, its certificate fingerprint and session parameters among them, and URLs it refuses before it connects, with the rule each breaks. | Read each accepted URL and compare its parts. Read each refused URL and expect a refusal, by the same rule where the client names one. |
| `group-rules.json` | Events of several servers that hold the same data, each at a time, and what a client then holds true of them. The table of what is sent again. | Play each trace to the part of the client that keeps what it knows of the servers, without a socket or a clock, and compare after each step. |
| `groups.json` | Scenarios of up to three scripted servers: what each tells and answers, what an application does, what it gets and what each server received. | Play each scenario to a pool on loopback, and compare what the application got and what each server received. |
| `names.json` | Names with the bracketed text a client writes each as, names it refuses to write, bracketed texts with the name each reads as or the rule it breaks, and statements with what each `[` in them opens. | Write each name and compare the text, and refuse each refused name. Read each text as one name or refuse it. Scan each statement and compare what each `[` opens and where it ends. |
| `fingerprints.json` | Certificates as PEM, each with its fingerprint, the SHA-256 of the `subjectPublicKeyInfo` bytes it holds. | Compute each certificate's fingerprint from its DER and compare it. |

## Features a client asks for

A client reads some frames and codes only once it asks for a [feature](connection.md#features) in its `Connect`. An entry that a client passes only when it asks for such a feature names it in `requires`: an array of the feature's names in the features table, such as `["SessionEnded"]`. The entries of `frames.json`, both `frames` and `malformed`, and the scenarios of `sessions.json` carry it. A client skips every entry whose `requires` names a feature it does not ask for, a name it does not know among them, and passes the kit by the rest. An entry without `requires` needs no feature. A scenario that shows a client faulting on a frame it did not ask for names the frame's feature too: a client that does not know the frame faults on it by the rule `opcode`, and one that knows it by the rule `body`, which the scenario expects.

So a release that adds a feature adds its entries without failing a client that does not ask for it yet, and a client that adds the feature declares it and replays them. The entries of `StatementDrained`, which the kit held before `requires`, name no feature.

## Canonical values

Every value in the kit has one JSON form, decided by its MQL type alone. A number that some JSON readers would round is written as a string, so no language loses precision reading the kit.

| MQL type | JSON form | Example |
|---|---|---|
| `INT8`, `INT16`, `INT32` | Number | `-128` |
| `INT64` | String of decimal digits | `"9007199254740993"` |
| `FLOAT32`, `FLOAT64` | String: the shortest decimal text that reads back as the exact value of that width ([float text](#float-text)), or `NaN`, `Infinity`, `-Infinity` | `"0.1"`, `"-0"`, `"1E+21"` |
| `DECIMAL` | String of the decimal value with its scale kept, and a `-` before a zero whose sign bit is set | `"12.50"`, `"-0.00"` |
| `BOOL` | `true` or `false` | `true` |
| `GUID` | String in lowercase hyphenated form | `"0193f2a1-7b5c-7d11-8e2a-91b7c4d05f13"` |
| `DATETIME` | String in ISO 8601 with seven fraction digits and the offset | `"2024-06-15T10:30:45.1234567+02:00"` |
| `DATEONLY` | String `yyyy-MM-dd` | `"2024-02-29"` |
| `TIMEONLY` | String `HH:mm:ss` with seven fraction digits | `"12:34:56.7890123"` |
| `STRING` | String | `"åäö"` |
| `BYTES` | String of lowercase hex, two digits a byte | `"00ff1080"` |
| `VECTOR` | Array of its components, each in the `FLOAT32` form | `["1", "-0.5", "0"]` |
| `OBJECT` | Object of its fields in schema order | `{"City": "Stockholm"}` |
| `ARRAY` | Array of its elements in their own forms | `[1, -2, 3]` |
| A pinned reference | Object of `Id`, the key in its type's form, and `Revision`, an `INT64`. The members are so named whatever the field and its target's key are called. | `{"Id": "7", "Revision": "1"}` |
| `NULL` | `null` | `null` |

A client compares values, not text:

- Two floating-point values are the same when their bits are the same, except that any NaN matches any NaN, so `-0` and `0` differ.
- Two `DECIMAL` values are the same when their sign, unscaled integer and scale are, so `1.00` and `1` differ and so do `-0.00` and `0.00`.
- Two `DATETIME` values are the same when their instant and their offset are.

Every value's text determines its bytes, except where a vector says `encodeExact: false`. Every byte sequence in the kit (`bytes`, `payload`, `frame`, `schema`, a row) is lowercase hex. The values of session outcomes, a row's columns among them, are compared the same way.

### Float text

The kit writes a floating-point value with the fewest significant decimal digits that read back as its exact value at its width, the one nearest the value where several are as short, and with `-` before a negative value, including negative zero (`"-0"`). With x the power of ten of its first significant digit, it is in plain decimal notation when x is at least -4 and below 17 for a `FLOAT64`, or below 9 for a `FLOAT32`: the digits, a `.` only before a fraction, `0.` and zeros before a value below 1, and no trailing zeros (`"100"`, `"0.000123"`, `"9007199254740992"`). Otherwise it is in scientific notation: one digit, `.` and the other digits when there are more, `E`, the sign of the exponent and at least two of its digits (`"1E+21"`, `"1.5E-07"`, `"3.4028235E+38"`, `"5E-324"`). A client that compares values never needs this form, and one that compares text writes it.

## parameters.json

The file holds one array, `parameters`. Each vector is one bound parameter, as [the parameter list](values.md#parameter-tags) of an `ExecuteMql` frame carries it after the parameter's name:

| Member | Meaning |
|---|---|
| `name` | What the vector shows. |
| `type` | The value's type, or `NULL` for the null tag. |
| `value` | The value, in its canonical form. |
| `tag` | The parameter tag byte. |
| `bytes` | The bytes after the tag. |
| `encodeExact` | Present and `false` when another encoder may write other bytes for the same value, a NaN's payload. A client must still decode `bytes` to the value. |

A client passes the kit when encoding each `value` gives exactly `tag` and `bytes`, unless `encodeExact` is `false`, and decoding each `tag` and `bytes` gives `value`.

## frames.json

The file holds two arrays. Each entry of `frames` is one complete frame:

| Member | Meaning |
|---|---|
| `name` | What the frame shows. |
| `direction` | `client` for a frame a client sends, `server` for one it receives. |
| `opcode` | The opcode byte, as a number. |
| `answers` | Present only on an Error that answers an ExecuteMql with flag `0x08`, as `ExecuteMql with flag 0x08`: that request decides the Error's layout ([unknown commit outcomes](requests.md#unknown-commit-outcomes)). |
| `payload` | The bytes after the opcode. |
| `frame` | The whole frame: the length prefix, the opcode and the payload ([framing](framing.md)). |
| `fields` | The decoded fields, named as the page that describes the frame names them. |
| `requires` | Present on a frame a client reads or sends only once it asks for a feature: the features it needs ([features a client asks for](#features-a-client-asks-for)). |

Byte fields such as `sessionState`, `resultKind`, `subscriptionKind`, `errorClass` and `flags` are numbers holding the byte's value. A field a frame does not carry, such as an MqlOk's `txId`, `subscriptionId` and `subscriptionKind` when it names none, or the `txId` of an Error whose `outcome` is `0`, is `null`. An Error without `answers` has no `outcome` or `txId` field. An ExecuteMql has `pageOffset` and `pageLimit` only when its `flags` has `0x04`, and `txId` only when it has `0x10`, and `maxStalenessMs` and `minPosition` only when it has `0x20`. Counts and ticks that can exceed 2^53 (`affectedCount`, `totalCount`, `timestamp`, `minPosition`, and a report's `number` and `epoch`) are strings of decimal digits, and a document key is an object of its `type` and its `value` in canonical form. A client passes the kit when it builds every `client` frame's `payload` from its `fields` and parses every `server` frame's `payload` to its `fields`. A `Connect`'s `features` is present only in a frame that carries the field ([features](connection.md#features)), so a `Connect` without it, as every 1.0 client sends, has no `features` member.

A [report](server-groups.md#the-report) is the `fields` of a ServerGroup, and the object `serverGroup` among those of a Connect-Ok that carries one. Its `self` and `writable` are indexes, `255` for none. Its `instance`, its `revision` and each server's `fingerprint` are their bytes in hexadecimal, and `fingerprint` is `null` for a server without one. An entry with a report, and one that [declares a read](server-groups.md#declared-reads), requires `ServerGroup`.

Each entry of `malformed` is a server frame's `name`, `opcode` and `payload` that breaks one rule of that frame, and its `requires` as in `frames`. It holds, for example, a marker byte with an undefined value, a field cut short, invalid UTF-8, a trailing byte, a blank server version, a negative schema level, a body of another length than its layout's, a subscription identifier of more than 255 bytes, a Pong of more than 64 bytes or a class or code a frame never carries. It holds SessionEnded frames whose reason is outside its alphabet too, StatementAnnotations frames that break a rule of their values, their count or their size, and [malformed reports](server-groups.md#malformed-reports) in a ServerGroup and in a Connect-Ok. An Ok entry also has `answers`, `Connect` or `ResetSession`, the request whose answer it is, which decides its layout ([Reset-Ok](connection.md#reset-ok)). An Error entry has `answers` when it answers an ExecuteMql with flag `0x08`, as among `frames`. A client passes the kit when its parser refuses every one, and on a connection each would fault it.

## results.json

The file holds `setup`, the statements that create and fill the collections the cases read, `cases` and `malformed`. Each case is one statement a server answered with rows:

| Member | Meaning |
|---|---|
| `name` | What the case shows. |
| `mql` | The statement. |
| `parameters` | The parameters bound to it, each a `name`, a `type` and a `value`. |
| `options` | The request options sent with it: `includeTotalCount`, `readSources`, and `pageOffset` and `pageLimit` for a page ([requests](requests.md)). |
| `schema` | The result schema payload after its request id ([result schema](result-schema.md)). |
| `rows` | Each row document after its request id, in the order the server sent them ([rows](rows.md)). |
| `end` | The answer's `ResultEnd`: `statementOutcome` and `totalCount`. |
| `varies` | JSON Pointers, from the case, of every value in `expected` a server chooses, which a [run against a live server](#results-against-a-live-server) binds. They are the `targetId` of each reference and the `collectionId` of each read source, collection identities its database's history decides. They are also each `enumId` and `typeId`, identities a server mints at random for an enum or a named type. The kit writes those as `00000000-0000-4000-8000-0000000000e1`, `00000000-0000-4000-8000-0000000000f1` and so on, in its schema bytes too. |
| `expected` | What the bytes decode to: `schema` and `rows`, and for a polymorphic result `extensions`. |

`expected.schema` holds the schema's `version` and its `fields`. Each field is its `name`, its `type` and whether it is `nullable`, and only what applies to it besides: `primaryKey`, a vector's `dimensions`, an object's `fields`, an array's `element`, `pinned` for a pinned reference, a reference's `targetId`, or `targetName` for a pending one, an `enumId` or `typeId`, `computed` as `virtual` or `stored`, and a polymorphic object's `discriminator` and `subtypes`. A polymorphic result also names its `discriminator` and its `subtypes`, each a `value` and the subtype's own `fields`.

A result whose request asked for read sources has `readSources` ([read sources](result-schema.md#read-sources)):

- its `reads`, each a `mode` (`Current`, `AsOf`, `Range`, `LastPer`, `PerRow` or `Unknown`), a `collectionId`, its instants `at` or `from` and `to` where its mode has them, each in the `DATETIME` form in UTC (`"at": "2026-01-15T09:30:00.0000000+00:00"`), and `validFrom` and `validTo`, each a path of ordinals or `null`;
- its `entries`, each a `path`, a `kind` (`Row` or `Computed`) and the indices of its `reads`.

A default, a computed expression, a reference binding and an object check are in the schema's bytes only, which a client parses to keep its place ([what a client must read](result-schema.md#what-a-client-must-read)). `expected.rows` holds each row as an object of its columns in canonical form, the `Envelope` column of a polymorphic result as its bytes. `expected.extensions` then holds, for each row, the subtype's own fields that its envelope carries, or `null` for a row without one.

Each entry of `malformed` is a `name`, a result `schema` payload and `rows`, made from what the server answered a case with by one change. The change breaks one rule of the [result schema](result-schema.md#malformed-schemas) or of a [row](rows.md#malformed-rows):

- a field name with a field path's syntax, or two names the same without regard to case, one pair of them by a mapping only Unicode 16.0 has ([names](result-schema.md#names));
- a nullable element of an array of scalars, objects, arrays or pins, of an inner array or of an array of arrays of polymorphic objects;
- a pinned element of an array of pins or of the inner array of an array of arrays of pins, or the pinned flag on the outer array of one;
- the polymorphic flag on an array of arrays, or a polymorphic mapping without the `Envelope` column or whose `Envelope` column differs in the case of its name, its engine-managed flag or its type;
- a NULL slot holding bytes, a polymorphic row whose columns and envelope disagree, or an envelope without the extension document its subtype's fields lay out.

With no `rows`, the schema is malformed. Otherwise the schema is sound and its one row is malformed. A client passes when its decoders refuse each.

A client checks its decoders offline by decoding `schema` and each of `rows` and comparing them with `expected`.

### Results against a live server

A client checks its whole stack online by running every statement of `setup` in order on a fresh database and then each case's `mql` with its `parameters` and `options`, and comparing the schema, rows and end it receives with the case's, the schema as its decoded fields rather than its bytes. The statements name their columns and order their rows, so the answers are the same on every server of this protocol but for two kinds of value.

The first is an identity. A collection's identity is allocated once in a database's life and never reused, so a statement that failed or was rolled back while creating a collection, or a collection dropped before, moves every later identity. At each place `varies` lists, the run binds the value its server sent instead of comparing it, and requires the same value at every later place that holds the same value in the kit. An enum's or a named type's identity is minted at random, so the run binds each `enumId` and `typeId` `varies` lists in the same way.

The second is an instant of the server's clock. The server that wrote the kit ran with a clock that stood at `2024-06-15T08:30:00Z`, every statement other than a query and every commit taking an instant one tick after the last while it stood ([the database's time](../MqlReference/temporal.md#the-databases-time-never-goes-backwards)). A live server's clock moves. The one column of the cases a server's clock writes is `Meta.CreatedAt` of each row of the cases `a polymorphic collection's rows` and `subtype fields added after the rows were written`, the only cases whose rows carry `Meta`, and an online run leaves it uncompared.

## sessions.json

The file holds `setup`, what the reference server was given before each server scenario, and `scenarios`. Each scenario is a session on one or more connections, step by step: the frames a client sends and receives, where either side ends its stream, and the outcome a client reaches after each step.

| Member of `setup` | Meaning |
|---|---|
| `users` | The server's users: each a `user`, a `password` and whether it is the server `administrator`. |
| `server` | Statements the administrator runs on a [server-level connection](connection.md#server-level-connections) when the server starts. |
| `database` | The database the scenarios use, fresh for each server scenario. |
| `statements` | Statements the administrator runs on that database, in order, before each server scenario. |
| `clock` | The instant the reference server's clock stood at. |

| Member of a scenario | Meaning |
|---|---|
| `name` | What the scenario is called, unique in the file. |
| `about` | What the scenario shows, in one sentence. |
| `section` | The protocol page section the scenario exercises, as `page.md#anchor`. |
| `kind` | `server`: the frames a client sends and the frames the reference server answered them with. `client`: server frames the kit scripts, sequences a correct server never writes among them, and what a client must do with them. |
| `requires` | Present on a scenario a client replays only once it asks for a feature, which a `Connect` of the scenario asks for or a frame it receives belongs to: the features it needs ([features a client asks for](#features-a-client-asks-for)). |
| `gate` | Present on a server scenario whose timing the reference server was held for, such as a statement held running until a cancel reached it, or in which a server plugin acted, as one that ends a session. It says what was held or what the plugin did. |
| `varies` | Where the scenario holds a value a server chooses ([values a server chooses](#values-a-server-chooses)). |
| `steps` | The steps, in order. |

Each step is an object with one of the members below, `connection` when it is not on connection 1, and `raw`, set to `true`, beside a `send` whose bytes no conforming client writes: a scenario numbers its connections from 1, each with its own request identifiers.

| Step | Meaning |
|---|---|
| `send` | A frame the client writes, in the frame shape of `frames.json`: `opcode`, `payload`, `frame` and `fields`. A `send` whose step sets `raw` to `true` holds bytes no conforming client writes, such as request identifier `0`, an identifier still pending, a protocol version other than `1`, a frame over the size limit, a request over the [pending-request budget](requests.md#pending-request-budget) or a CancelRequest naming a request that awaits no answer. Bytes that are not one whole frame are written as `bytes`. |
| `receive` | Bytes the server writes, a frame in the same shape or, when they are not one whole frame, such as part of one, `bytes`. A frame whose body the reference parser refuses has no `fields`. |
| `expect` | An outcome the client has reached once it processed every step before it ([outcomes](#outcomes)). |
| `close` | `client`: the client ends its side of the connection. `server`: the server's stream ends after the bytes received before this step. |

### Outcomes

The `expect` steps after a step list every outcome the client reaches there, in any order, and a client reaches no outcome a scenario does not list. Once the client ends its side of a connection, the scenario lists no more outcomes on it. Messages are for people and appear in no outcome. An outcome is one of these objects:

| Outcome | The client reports |
|---|---|
| `answer`, with `result` `connected`, `schemaLevel` and `serverVersion`, and `serverGroup` when the Connect-Ok carried a report | The request's [Connect-Ok](connection.md#connect-ok). |
| `answer`, with `result` `reset` and `schemaLevel` | The request's [Reset-Ok](connection.md#reset-ok). |
| `answer`, with `result` `rows`, `sessionState`, `totalCount` when the ResultEnd carried one, `rows`, and `annotations` when a StatementAnnotations came before the ResultEnd | The rows of the request's answer, each decoded by the answer's result schema into an object of its columns in [canonical form](#canonical-values). |
| `answer`, with `result` `ok`, `sessionState`, `resultKind`, `affectedCount`, and `txId`, and `subscriptionId` with `subscriptionKind`, when the MqlOk carried them, and `annotations` when a StatementAnnotations came before it | The request's [MqlOk](requests.md#mqlok). |
| `answer`, with `result` `error`, `errorClass` and `code`, `sessionState` when the request's own Error carried it, and `annotations` when a StatementAnnotations came before it | The request's [Error](requests.md#error), or the [SessionTerminated](push.md#sessionterminated) or [SessionEnded](push.md#sessionended) notice that failed it. |
| `answer`, with `result` `cancelled`, `sessionState`, and `annotations` when a StatementAnnotations came before the terminal frame | A request the client cancelled whose terminal frame the [cancellation](requests.md#cancellation) table reports as cancellation. |
| `answer`, with `result` `unknown` | A request that failed without its answer, because the connection faulted, the server's stream ended or the client closed the connection: an ExecuteMql whose outcome is unknown, or a `Connect` or `ResetSession` whose connection failed, which has no outcome to know ([handshake failures](connection.md#connect)). |
| `pushed`, naming the frame, with its fields | A push to a subscription the client routes, of a frame its [kind](push.md#subscription-kinds) allows, its fields as in `fields` except its message. A push to an identifier the client does not route reaches no outcome. A SchemaChanged is `pushed` too, and so is a [ServerGroup](push.md#servergroup), unless its report is [not newer](server-groups.md#when-reports-arrive) than the one read before it. |
| `pong`, the echoed bytes | A Pong that echoes the oldest Ping awaiting one. |
| `fault`, a category | The client faulted the connection on a [malformed frame](framing.md#malformed-frames): it stops reading, fails every request awaiting its answer as `unknown` and ends every subscription. |
| `closed`, `true` | The server's stream ended at a frame boundary. |
| `closes`, `true` | The client ends its side of the connection on its own, sending nothing more on it, as it does after a [ResetSession that failed](connection.md#reset-ok). Every request still awaiting its answer is then `unknown`. |
| `terminated`, `true`, with `errorClass` and `code`, and `reason` when the notice was SessionEnded | The server ended the session with SessionTerminated, or with SessionEnded for a server plugin, whose class and code fail every request awaiting its answer. A client reports the reason SessionEnded names. |

A `ConnectWithSessionParameters` whose parameters are all optional, refused with `UNKNOWN_OPCODE` by a server that predates it, reaches no outcome. The client sends a plain `Connect` in its place ([servers without ConnectWithSessionParameters](connection.md#servers-without-connectwithsessionparameters)), and that `Connect`'s answer is the outcome. A StatementAnnotations reaches no outcome of its own: its values reach the `annotations` of the answer it came before, an object of each value's name, in ordinal order, to its `type` and `value` as the frame's `fields` give them. A client that faulted, read SessionTerminated or SessionEnded, reached the end of the server's stream or closed the connection reads nothing more on it. The fault categories name the rule the frame broke:

| Category | The frame |
|---|---|
| `framing` | Has a length below 1 or above 16 777 216, or the stream ended inside it ([framing](framing.md#frame-header)). |
| `opcode` | Has an opcode outside the server-to-client rows of the [opcode table](framing.md#opcodes), including a client's own opcode. |
| `correlation` | Names a request identifier no request awaits the answer of, never sent or already answered ([routing incoming frames](framing.md#routing-incoming-frames)), or is a Pong when no Ping awaits one or whose echo is not the oldest one's ([heartbeat](connection.md#heartbeat)). |
| `order` | Answers a request sent behind one that still awaits its terminal frame, other than the refusal of a request over the pending budget ([answers](requests.md#answers)). |
| `grammar` | Is out of place in its request's [answer](requests.md#answers), such as an Ok answering an ExecuteMql, a Row before the ResultSchema or an MqlOk after it, a second StatementAnnotations or a Row after one, or follows a [SessionTerminated](push.md#sessionterminated) or [SessionEnded](push.md#sessionended), which a client that stops reading at the notice never sees. |
| `body` | Has a body that breaks its layout or its rules. The layout breaks with a marker or enumerated byte outside its values, a field cut short, bytes after the last field, text that is not strict UTF-8 or a value outside its range. The rules break with a Row that does not fit its schema, a Connect-Ok of another protocol version, a ResultEnd with a total count its request did not ask for, a correlated frame shorter than its four-byte request identifier or a Pong longer than 64 bytes. They also break with a SchemaChanged not above every level before it or on a connection bound to no database, or with a Reset-Ok, or a Connect-Ok of the database the connection is bound to, below a level read before it ([SchemaChanged](push.md#schemachanged)). And they break with an MqlOk naming a subscription the client still routes, a push its subscription's kind does not allow, or a class or code SubscriptionEnded, SessionTerminated or SessionEnded never carries, or a SessionEnded reason outside its [alphabet](push.md#sessionended). They break, too, with a SessionEnded before a Connect-Ok or on a session whose `Connect` did not ask for it ([SessionEnded](push.md#sessionended)), and so do a StatementAnnotations ([StatementAnnotations](requests.md#statementannotations)), a ServerGroup and a Connect-Ok with a report ([malformed reports](server-groups.md#malformed-reports)). |

A client passes a `fault` step when it faults the connection at that step. The category is for a client that reports which rule broke, and a client need not report it.

### Values a client chooses

Request identifiers are fixed in the script, counted from 1 on each connection in the order of their first use. A client that chooses its own maps each of the script's to its own in the order of first use, in the frames it sends and receives and in the outcomes. A Ping's payload is the client's choice too: a client that sends another one expects a Pong that echoes the scenario's Ping to echo the payload it sent, and a Pong that does not echo the scenario's Ping to echo something other than its own.

### Values a server chooses

The values a server chooses are fixed in the kit, so the file is the same on every run of the generator. The reference server's version text is written as `0.0.0-kit`, and the `instance` of its reports as `0100000000000000`. The transactions a scenario begins are `00000000-0000-4000-8000-000000000001`, `00000000-0000-4000-8000-000000000002` and so on, in the identifier field and in the message that names it. The server's clock stood at `setup.clock`, every statement other than a query and every commit taking an instant one tick after the last while it stood.

`varies` lists, as JSON Pointers from the scenario, every place that holds such a value: a server version, a schema level, a transaction identifier and the message naming it, a subscription identifier, a change notification's timestamp, the instance of a report, and a message that names the database, whose name a run may choose ([the database's name](#the-databases-name)). A run against a live server binds each distinct value at those places to the value its server sent at the first of them, and requires every later place in `varies` that holds the same value in the kit to hold the bound one. A step that holds such a value is compared field by field, its other fields exactly, instead of byte for byte.

### The database's name

The scenarios use the database `setup.database`, `shop`, which a run against a live server may replace with a database of its own name, a name of letters, digits and `_` that needs no escaping in brackets. It writes that name in place of `setup.database` in each `send` step's `dbName` and in its `mql` wherever the statement names the database (`DROP DATABASE [shop]`), builds each such frame from its fields instead of sending its bytes, and binds each message `varies` lists as it binds every other value there.

### How a client passes

A client replays every scenario without a raw step, of either kind, whose `requires` names only features it asks for, against its protocol core, one core for each connection. For each `send` it issues the command the fields describe, such as a Connect with those credentials, asking for the `features` the step carries and for none without them, or an ExecuteMql of that statement with those options, and compares the frame it writes with `frame`. A ConnectWithSessionParameters also gives the step's `parameters`, in any order, since the frame orders them by name. The plain `Connect` a client sends on its own in place of a refused one is the next `send` step, whose frame it compares without issuing a command. For each `receive` it hands the core the bytes, and for each `close` it ends its side or hands the core the end of the server's stream. After each step it compares the outcomes the core reports with the `expect` steps that follow it. A client passes when every scenario it replays matches.

A client checks a live server with the server scenarios that have no `gate`, on a server with the `setup` users, after running `setup.server` once, and for each scenario on a fresh database set up by `setup.statements`. It writes each `send` step's bytes, a raw step's as they are, and compares each frame it receives on a connection with the next `receive` step of that connection, binding the values `varies` lists. It follows the order in which the scenario lists the steps of different connections, and expects the end of the stream where a `close` step names the server. A scenario with a `gate` depends on timing, or on a plugin's act, that a live server does not reproduce, and is replayed against a client's core only. The two gated scenarios with raw steps, `request identifier still pending` and `pending-request budget`, show what the reference server does with bytes no conforming client writes, so neither is replayed at all. What a client receives in each is replayed in a client scenario of its own, `end of stream with a request pending` and `budget refusal ahead of an earlier answer`, the latter with the reference server's own refusal.

## urls.json

The file holds two arrays of URLs read by the grammar of [connection URLs](connection.md#urls). Each entry of `accepted` is a URL a client reads:

| Member | Meaning |
|---|---|
| `name` | What the vector shows. |
| `url` | The URL. |
| `scheme` | `tcp` or `tcps`, in lower case. |
| `user` | The percent-decoded user name, or `null` when the URL has no user information. |
| `password` | The percent-decoded password, `""` when the user information ends with its `:`, or `null` when it has no `:`. A client may read a missing password as an empty one, since a `Connect` carries the same bytes for both. |
| `host` | The host as the URL writes it, an IPv6 address without its brackets, the first one of a URL with several addresses. |
| `port` | The port of that host, `5150` when the URL names none. |
| `addresses` | Only on a URL of several addresses: all of them in the URL's order, as objects of `host` and `port`. |
| `reads`, `direct`, `group` | Only on a URL that gives them: the text of `reads`, `direct` as `true` or `false`, and `group` as 36 lower-case characters. |
| `stalenessMs` | Only on a URL with `staleness`: its number of milliseconds. |
| `fingerprints` | Only on a URL with more than one fingerprint: all of them in the URL's order, written as `fingerprint` is, which holds the first. |
| `database` | The percent-decoded database, `""` when the URL has no path or a lone `/`. |
| `serverLevel` | Whether the URL opens a [server-level connection](connection.md#server-level-connections), its database being empty or only [white space](framing.md#white-space). |
| `fingerprint` | The URL's certificate fingerprint as 64 upper-case hexadecimal digits, without its `:` separators, or `null` when the URL names none. |
| `sessionParameters` | Only on a URL with `set.` parameters: the session parameters they give, each required, as objects of `name` and `value`, percent-decoded, in the order a client writes them in a [ConnectWithSessionParameters](../Clients/conventions.md#session-parameters-at-connect). A URL without them has no such member. |

Each entry of `refused` is a URL a client refuses before it opens any connection, with `name`, `url` and `rule`, the one rule of the grammar the URL breaks:

| `rule` | The URL |
|---|---|
| `scheme` | has a scheme other than `tcp` or `tcps`, in any case, or no `://` after it. |
| `query` | holds a query with anything but the parameters a URL has: a `?` with nothing after it, an empty parameter, or a parameter whose name, as written, is none of `fingerprint`, `reads`, `staleness`, `direct` and `group` and does not begin with `set.`, each in lower case. |
| `address` | has more than 64 addresses, or the same one twice: one port, and hosts equal without regard to ASCII case or that are one IPv6 address. |
| `reads` | has a `reads` whose value is none of the five. |
| `staleness` | has a `staleness` that is not 1 to 9 ASCII digits and `ms`, `s`, `m` or `h`, or is outside `1ms` to `1h`. |
| `direct` | has a `direct` other than `true` and `false`, or `direct=true` beside several addresses. |
| `group` | has a `group` that is no GUID written `8-4-4-4-12`, or one of zeros alone. |
| `fragment` | holds a `#`. |
| `path` | has more than one path segment, including a `/` after the database. |
| `at` | holds a second `@`. |
| `user` | has user information whose user name is empty. |
| `percent` | has a `%` that two hexadecimal digits do not follow. |
| `utf8` | holds text, or percent-decodes to bytes, that is not strict UTF-8. |
| `host` | has an empty host, a host holding `[`, `]` or `%` outside brackets, or a bracketed host followed by something other than `:` and a port. |
| `ipv6` | has a bracketed host that is no IPv6 address, including a `[` without its `]`, or that names a zone. |
| `port` | has a `:` after its host followed by no port, by anything but 1 to 5 ASCII digits, or by a number outside 1 to 65535. |
| `fingerprint` | has a `fingerprint` parameter whose value, percent-decoded, is not 64 hexadecimal digits with an optional `:` between two pairs, including an empty value and a parameter without `=`, or has more than one fingerprint beside a single address, more than 64, or the same one twice. |
| `duplicate` | names a parameter other than a `set.` one more than once. |
| `tls` | is a `tcp` URL, its scheme in any case, with a `fingerprint` parameter. |
| `set` | has a `set.` parameter without `=`, one whose name decodes to other than 1 to 127 bytes or holds a character other than an ASCII letter, a digit, `_` and `.`, one whose value decodes to more than 4,096 bytes, two whose names are equal without regard to case, or more than 64 of them. |

Every refused URL breaks exactly one rule, so a client that checks the rules in its own order still finds the same one. Some accepted databases hold one white space character each, every one together, characters that are no white space, such as U+001C, U+180E, U+200B and U+FEFF, or a name between no-break spaces. They hold a client's `serverLevel` to the [White_Space](framing.md#white-space) set, rather than to its language's own space test or the six characters MQL skips between tokens, and show that a database that is not blank is read as it is written. The `utf8` vectors percent-decode to bytes that are not strict UTF-8: text that is not UTF-8 before any decoding cannot stand in the kit's JSON, so a client whose strings can hold such text checks that case itself.

A client passes when it reads each accepted `url` as the members beside it, comparing `host` as an address where it rewrites an IPv6 address in another text form, `fingerprint` as the bytes it names and `sessionParameters` in the order it would write them, none where the member is absent, and refuses each refused `url` without opening a connection. A client whose refusal names the rule it breaks names `rule`.

## fingerprints.json

The file holds one array, `certificates`, of self-signed certificates, each with the [fingerprint](connection.md#transport) a client computes for it:

| Member | Meaning |
|---|---|
| `name` | What the certificate shows, such as `ecdsa-p256` or `rsa-2048-without-null`. |
| `pem` | The certificate as PEM, its DER in base64 between the `BEGIN CERTIFICATE` and `END CERTIFICATE` lines, with LF line ends. |
| `fingerprint` | The SHA-256 of the DER bytes of the certificate's `tbsCertificate.subjectPublicKeyInfo`, as 64 upper-case hexadecimal digits. |
| `note` | Why the certificate is in the kit. |

The certificates cover the key encodings a client must hash as the certificate writes them: RSA, RSASSA-PSS with its parameters, ECDSA on P-256 and P-384 named by their curves, ECDSA on P-256 with explicit curve parameters, Ed25519, and the key of `rsa-2048` written without the NULL parameters of its AlgorithmIdentifier, whose fingerprint differs from `rsa-2048`'s. A client that re-encodes the key it parsed, rather than hashing the bytes the certificate holds, computes `rsa-2048`'s fingerprint for that one. `x509-version-1` is a version 1 certificate, whose `tbsCertificate` opens with its serial number rather than a `[0]` version, so a walk that expects the version finds the wrong element. `renewed-first` and `renewed-second` hold one key in two certificates with different serial numbers and validity periods, as a server's renewal issues them, and share a fingerprint. The certificates are fixed, so the file is the same at every regeneration of the kit, and their validity periods play no part. A client passes when it computes each `fingerprint` from the DER of each `pem`.

## names.json

The file holds the vectors of [bracketed names](../MqlReference/syntax.md#characters-in-a-bracketed-name) and of what a `[` opens ([square brackets](../MqlReference/syntax.md#square-brackets-names-and-arrays)), which a client that writes names into statements, from a code generator or a template, or scans a template for its parameters, implements. Every entry has a `case`, what the vector shows. Each entry of `written` is a name a client writes:

| Member | Meaning |
|---|---|
| `name` | The name. |
| `text` | The bracketed text a client writes it as: `[`, the name with each `]` doubled, and `]`. |
| `field` | Whether a field may take the name, as a field and a result field, which holds none of `.`, `[` and `]`, the structure of a field path. |
| `subtype` | Whether a subtype may take the name, as may a relation alias, a common table expression's name and an array element's alias, which hold neither `[` nor `]`. |

Each entry of `refused` is a `name` a client refuses to write, with the `rule` it breaks:

- `empty`, the empty name, which is no name;
- `white-space`, a name of [white space](framing.md#white-space) alone;
- `nul`, a name holding NUL, which no statement text holds. A name that is not well-formed UTF-16, which a client refuses too, cannot stand in the kit's JSON, so a client whose strings can hold one checks that case itself.

Each entry of `read` is a `text` that reads as one bracketed name, with the `name` it reads as. Each entry of `unread` is a `text` that does not, with the `rule` it breaks:

- `unclosed`, the text ends before a `]` that no other `]` follows;
- `trailing`, the name closes before the text ends;
- `empty`, the brackets hold nothing, as `[]` does, which MQL reads as an element marker, or as an empty array where an array may begin, and never as a name ([square brackets](../MqlReference/syntax.md#square-brackets-names-and-arrays));
- `white-space`, the name is white space alone;
- `nul`, it holds NUL.

Each entry of `brackets` is a statement `text` with `opens`, one entry for each `[` outside its strings, comments and names, in order:

- `at`, the offset of the `[`;
- `kind`, what it opens: `name`, `element` for the element marker `[]`, or `array`;
- `end`, the offset right after the construct: the name's closing `]`, the marker's `]` or the `]` that closes the array. An offset counts UTF-16 code units. Every text is ASCII but the one that holds a no-break space (U+00A0) after a `:` and its `[`, which MQL does not skip as white space between tokens, so that `[` opens a name. That character is one UTF-16 code unit and one code point, and two UTF-8 bytes.

A client passes when it writes each `written` name as its `text`, refuses each `refused` name, reads each `read` text as its name and refuses each `unread` text, and, where it scans statements, finds each `brackets` entry's `opens` from its `text`.

## group-rules.json

The file tests the part of a client that keeps what it knows of several servers ([the rules](../Clients/server-groups.md#the-rules)). That part has no socket, no clock and no random numbers of its own: every step gives the time and what was drawn, so a trace has the same result in every language. The file is written by hand, and holds:

| Member of the file | Meaning |
|---|---|
| `timers` | The [timers](../Clients/server-groups.md#timers) and limits the traces run by, those that end in `Ms` in milliseconds. |
| `timersWithoutWatches` | Those only a client without background work has: `nextCheckMs`, after which the next check begins beside one that runs. |
| `rules` | Every rule by name, with one sentence that says what it is. |
| `sentAgain`, `keepsServer`, `settled` | The tables of [what is sent again](#what-is-sent-again). |
| `positions` | Texts of a [position](../Clients/server-groups.md#own-writes), each with its `group`, its `value` as a string and its `database`, or with `valid` set to `false`. |
| `traces` | The traces. |

A letter stands for a server: `a` has the id `a` and the address `a.test:5150`. A number stands for a group: `1` is `00000000-0000-4000-8000-000000000001`.

| Member of a trace | Meaning |
|---|---|
| `name`, `about` | What the trace is called, unique in the file, and what it shows. |
| `section` | The section of [several servers](../Clients/server-groups.md) it exercises, as the anchor. |
| `rules` | The rules it shows. Each rule has at least one trace. A client that notes which rule decides can hold itself to this list. |
| `given` | The addresses the application gave, in its order. |
| `servers` | The servers every report of the trace lists, unless the report has its own. `b@x` is the server `b` at the address `x.test:5150`. An object holds the `server` and its `fingerprint`. |
| `options` | The application's settings, where they are not the defaults: `direct`, `group`, `ownWrites`, `trustsFingerprints`, `true` when it trusts by fingerprint, and `watches`, `false` for a client without background work. |
| `random` | The part of its step that a `Down` server's check waits, and a call before it asks a server again that refused its `Connect` for now, a number from 0.5 to 1. The whole step when it is left out. |
| `steps` | The steps, in order. |

Each step has `at`, the milliseconds since the first step, one event, and `then`. The client first acts on every timer due up to `at`, each at its own time, and then on the event. `then` covers both:

| Event | Meaning |
|---|---|
| `start` | The application makes its first call, which asks nothing yet. Always the first step. |
| `report` | The client read a [report](server-groups.md#the-report) at the address `from`. When a check runs there, its Connect-Ok carried the report. `openedFor` names the server the connection was opened for, where another has the address by now. |
| `noReport` | The Connect-Ok read at the address `from` carried no report, though the client asked. |
| `failed` | Something failed on `server`, named in `by`, which the next table explains. With `call`, it was the connection opened for that call. |
| `answer` | A statement was answered on a connection to `from`, which counts as its [last answer](../Clients/server-groups.md#pools-and-watches) for a client without watches. |
| `pong` | The watch of `from` measured a round trip of `roundTripMs`. |
| `inUse` | The number of connections in use from now on, for each server named. |
| `choose` | The call numbered `call` asks for a server: a write without `reads`, and a declared read with `reads` and, unless it is current, `stalenessMs`. `after` is a position as text, `database` the call's database, `shop` when left out, and `failedOn` the servers the call already failed on. `goesOnFrom` is the number of the call's attempt before, which an `ended` told of, and in place of `failedOn` everything that follows from that attempt and those before it holds for this one: its time, its pause and the servers it failed on. `draw` holds the two numbers it [draws](../Clients/server-groups.md#choosing-a-server), 0 and 0 when left out. |
| `left` | The call numbered `call` has its connection, or its caller gave up. |
| `ended` | The attempt of `call`, which had its connection, ended on its server, and [what is sent again](#what-is-sent-again) says that its work is, by `next`: `changed`, `again` or `uncounted`. `unit` is the number drawn from 0 up to 1 for the pause, and `attempts` the number of attempts the application allows, 5 when left out. |
| `position` | An answer from `database` carried `value` and, when `true`, `current`, to a statement sent at `sentAt`, now when left out. Or `lost` is `true`: the client learned that the answer to a write was lost. |
| `close` | The application closes the pool. What follows changes nothing. |
| `wait` | Nothing but time passed. |

| `by` | What failed |
|---|---|
| `opening` | A connection could not be opened: the one for `call`, or else the running check. |
| `ping` | A watch got no Pong in time. |
| `ended` | A connection ended in use, or a watch read SessionEnded or SessionTerminated. |
| `watchEnded` | A watch ended while idle. |
| `credentials` | The server refused the sign-in. |
| `certificate` | The client does not trust the server's certificate. |
| `connectRefused` | The server refused the `Connect` of `call` [for good](../Clients/server-groups.md#choosing-a-server), and not for its user. |
| `connectBusy` | The server refused a `Connect` for now, with the class `Transient` or `ResourcePressure`: the one of `call`, or else the running check. |
| `silent` | Without watches, the connection opened for `call` is not open after 1 s. It goes on as the server's check, which then answers or fails as any other. Without `call`, an idle connection answered no Ping in that time. |

A `report` has the fields of the wire, those left out at these values:

| Member | When left out |
|---|---|
| `group`, `revision` | `1` |
| `instance` | `1`. It counts the starts of one server, and no two servers ever share an instance on the wire. |
| `number` | One more than the last report of the same server and `instance`, `1` for the first. |
| `epoch`, `flags` | Never left out. `flags` holds `writes`, `reads`, `staleReads` and `outcomes`, for the bits `0x01` to `0x08`. |
| `stalenessMs` | `0`. `null` stands for unknown. |
| `reason` | None. |
| `servers` | The trace's `servers`. |
| `self` | The server whose letter is that of the address. `null` stands for none. |
| `writable` | The server itself when `flags` holds `writes`, otherwise none. |
| `over` | The check that runs at the address, or else a connection of the pool. `connection` is one of the pool although a check runs. `through` is one opened without `ServedHere`, to be carried on. |

`then` names only what the step checks. A member it holds is compared whole. A server is named by its id, and by its address only until it has one, and `a@g` is the server `a` at the address `g.test:5150`. In an event, an address still names the server the client reaches there, also when that server has an id:

| Member of `then` | What the client holds |
|---|---|
| `group` | The group's [state](../Clients/server-groups.md#states). |
| `states` | The state of each server named, `null` for one the client does not know. The others are not compared. |
| `writable` | The server a write would go to now, or `null`. |
| `check` | Every server whose check began at this step, with its address when that is not its own letter's, sorted. An opening that goes on as a check is none that began. |
| `closeCheck` | Every server whose check, still running, was closed since no call is without a connection, sorted. Only a client without watches does so. |
| `ping`, `probe` | Every server whose watch sent a Ping, and every one whose connections that await an answer did, sorted. |
| `probeShort` | Every server whose watch and whose connections that await an answer sent a Ping with the [short time](../Clients/server-groups.md#timers), `shortPongMs`, sorted. |
| `close`, `closeThrough`, `forget` | Every server whose idle connections closed, whose connections that carry work on closed, and that the client knows no more, sorted. |
| `chosen` | What each call was given at this step, by its number: a server, `wait`, `{"through": "b"}` for a connection to `b` that does not ask for `ServedHere`, or `{"error": …}`. It holds every call given something, and a call that goes on waiting is given nothing. |
| `bounds` | What the call chosen at this step is sent with, if it were sent now: `maxStalenessMs` and `minPosition`, or `null` when it is sent without the Read flag. |
| `trusts` | The fingerprint of the list the client trusts for each server named, or `null`. |
| `roundTrips` | The average round trip of each server named, or `null`. |
| `changed` | Whether the application is told of a change. |
| `pauseMs` | How long the pause after the attempt that `ended` at this step is, in whole milliseconds, rounded down, or `null` when nothing is sent again and the call fails with what ended that attempt. After `again`, the next `choose` comes when the pause is over. After the others it comes at once, and the rules [hold the pause](../Clients/server-groups.md#how-often-it-is-sent-again) for the servers the call failed on. |

An `error` is a code of the client's own [errors](../Clients/server-groups.md#errors), `opening`, `credentials`, `certificate`, `connectRefused` or `connectBusy` for a server's own failure, `last` for the failure that ended the call's last attempt, `after` for a refused position, or `closed` for a closed pool.

A client passes when every trace matches after every step. One that always has background work passes over the traces with `watches` set to `false`, and one that never has plays only those.

### What is sent again

`sentAgain` is the table of [what is sent again](../Clients/server-groups.md#what-is-sent-again), whole. Each row holds what it is about and `next`, and a member it leaves out stands for every value. So each combination of work and end is in exactly one row, and a client tests them all:

| Member | Values |
|---|---|
| `work` | `statement`, a statement that is not a declared read, or a batch whose statements [cannot commit by themselves](../Clients/server-groups.md#what-is-sent-again), `declaredRead`, `transaction`, a transaction function, and `pinned`, what runs on a lease, in a transaction begun by hand or on a single connection. |
| `end` | `notWritten`, `notRun`, when a SessionEnded or SessionTerminated failed it, `answered`, with an error, and `lost`. |
| `class` | For `answered`, the error's [class](requests.md#error-classes), or `unknown` for a byte the client does not know. |
| `outcome` | For `answered`, `0`, `1`, or `null` when the error does not say it. |
| `refusedUser` | For `answered` on a declared read, whether a server that only reads refused the user. |
| `rows` | Whether the application was handed a row. |
| `commitWritten` | For a transaction, whether its `COMMIT` was written. |
| `next` | `again`, as the next of the attempts that are counted, `changed`, again within the time for a [change](../Clients/server-groups.md#how-often-it-is-sent-again), `uncounted`, again after an attempt of which nothing was written, `onWritable`, once on the server that takes writes, `settle`, ask what became of the transaction, `unknown`, fail with an unknown outcome, or `fail`, with the error that ended the attempt. |

`keepsServer` lists the classes after which the server does not count as one the call failed on.

`settled` holds what follows when the client asked [what became of a transaction](../Clients/server-groups.md#a-lost-commit): after the `answer`, after an error of one of the classes in `refused`, when the answer was `lost`, and when the server does not answer such questions or the time is over, `notAnswered`. `next` is `return`, `changed`, the work again as above, `ask`, once more after a pause, or `unknown`.

## groups.json

The file holds scenarios of up to three scripted servers on loopback, played to the client's pool. Beside its result, each says what every server received, which shows that nothing was sent twice.

| Member of the file | Meaning |
|---|---|
| `times` | The timers the client is set to for the scenarios, in milliseconds, named as in `group-rules.json`. |
| `answers` | What a server sends for a statement, by the statement's text up to its first space, unless the server's own `answers` say otherwise. |
| `frames` | Whole frames in hexadecimal, by name. A frame whose opcode, its fifth byte, is `0x80` or more carries the request's identifier in the four bytes behind it, zero here. |
| `scenarios` | The scenarios. |

An answer is a list. Each entry is the name of a frame, `done`, which is `done, in the transaction` between `BEGIN` and `COMMIT` and `done, no transaction` elsewhere, `(close)`, which ends the connection, `(deaf)`, after which the connection answers no Ping, `(silent)`, after which the server answers nothing any more on any connection, as a process that was stopped, or an object:

- `{"push": …}`: the server takes this report as its own and writes it as a ServerGroup on every connection that asked, on the one it answers too, before its next entry.
- `{"change": {"b": …}}`: another server takes this report and pushes it. The one that answers waits with it until the client has a watch on that server, unless the client keeps no watches. Otherwise the client might learn of the change only after the next entries, and what it then does is right too.
- `{"waitMs": 300}`: the server waits so many milliseconds before its next entry.
- `{"frame": "row", "times": 1000}`: the server sends this frame so many times.

An answer that is a list of lists is one answer for each time the statement arrives, the last for every later time. It counts the arrivals over all connections, and over all servers `countsAnswersAcross` names. A request without an answer is never answered. A `ROLLBACK` is answered by the server's own `answers` too, and ends the transaction. A server answers each Ping and ResetSession by itself, a Ping also while it waits with an entry of an answer, and a CancelRequest changes nothing.

| Member of a scenario | Meaning |
|---|---|
| `name`, `about`, `section` | As in `group-rules.json`. |
| `url` | The URL the pool is made with. `{a}` stands for the address of server `a`, `127.0.0.1` and the port it listens on. |
| `ownWrites` | `false` where the pool is made with own writes turned off. |
| `times` | The timers the client is set to for this scenario in place of the file's. The file's hold for those it does not name. |
| `servers` | Each server: `tells`, its report in the members of `group-rules.json`, or none when it tells of no group, and its `answers`. `dead` is `true` for an address where nothing listens, and `silent` for one that accepts connections and never answers. `refuses` names the frame that answers a Connect in place of Connect-Ok: `watch` for one without a database, `session` for one with. A list holds one for each `Connect` with a database, `null` for a Connect-Ok, the last for every later one. `leastAgeMs` is the least `AGE` a [question about a transaction](../Clients/server-groups.md#a-lost-commit) must give, 1 when left out. The id of a server is its letter. `needsNoWait` is `true` where a question about a transaction may leave out its `WAIT`, as an application's may. `readsBytesPerSecond` is the most the server reads from each connection in a second, with a receive buffer of 64 KiB. An entry with `leadsTo` is an address and no server: a new connection there reaches the server it names, and stays with it. |
| `run` | What the application does, one step after another. |
| `then` | `received`: the statements each server named received over all its connections, in order, each up to its first space. Connects, Pings, resets and `ROLLBACK` are left out. `b or c` names the statements of the two together. `atMost`: how many of them each server named received at the most, where their number depends on the pauses drawn. `declared`: for the same statements, the bounds each was sent with as a declared read, with `minPosition` `null` for none, or `null` for a statement that is no declared read. |

A step of `run` is `execute` or `query`, which runs one statement on the pool, a `query` as its rows arrive, `transaction`, a transaction function that executes the statements listed, or `change`, new reports of the servers named, each pushed at once. The others are:

- `batch`: the statements listed, which the application gives the pool as one batch, by the client's own method for it. The client puts its `BEGIN` and its `COMMIT` around them, and `received` holds those two as well. A server plays its answers one after another, so behind a `(close)` it neither answers nor counts what the client sent with the statement before.
- `function`: a function the application gives the pool, for the server that takes writes, which executes the statements listed on the connection it is given. An object among them is a statement on another pool, made with its `url` for that statement, whose failure the function lets through.
- `lease`: a connection the application takes from the pool, on which it executes the statements listed before it gives the connection back.
- `transactionOutcome`: the application asks what became of the transaction whose outcome the last step left unknown, by the client's own method and with an age of `ageMs`.
- `leads`: the address named leads to another server from now on. The connections it has stay as they are.
- `together`: the steps listed, all at the same time.

`parameterBytes` gives an `execute` a parameter `Big` that holds so many bytes, which makes its request long and changes nothing else. A `query` may have `read`, what the call itself asks for: `reads`, `stalenessMs` and `after`, a position as text. `during` makes a change so many milliseconds after the call began, while it runs. With `standStillMs` in place of `change`, the client's whole process stands still for so long, its timers and its reading too, whether the scripted servers do or not. `cancelAfterMs` is when the caller cancels. With `pauseMs`, the application of a `query` takes its first row and then none for so many milliseconds. With `leaveAfterRows` it takes so many rows and leaves the others, as an application that breaks off its loop does. `withinMs` bounds the call's time, and `atLeastMs` is what it takes at the least. The step's `then` holds what the call gave, and what it leaves out is not compared:

| Member | Meaning |
|---|---|
| `outcome` | `success`, `unknown`, the error for a transaction whose outcome is unknown, `connection`, the failure of the connection, `cancelled`, `refused`, the client's own refusal of an argument, `<Class>/<CODE>`, the server's error, or a code of the client's [errors](../Clients/server-groups.md#errors). `failed` is any error, where clients report the same end in different ways, as they do for a batch. |
| `runs` | How often the function's work ran, a transaction function's too. |
| `rows` | How many rows the application was handed. |
| `position` | The pool's position, as text. |
| `answer` | The answer to `transactionOutcome`: `committed`, `not-committed`, `running` or `unknown`. |
| `writable` | The server that takes writes in the client's own view, which the player waits for up to a second. |

A client without background work begins the next check beside one that has run for 100 ms here, in place of 1 s, so that `withinMs` holds for it too. One that runs one call at a time leaves out "an address that leads to another server", the one with `together`. One that never gives the application a connection without a transaction for a function leaves out the two with `function`, "a function whose failure comes from elsewhere" and "a function whose own write is refused". A player runs "a process that stands still" and "a process that stands still as another server takes over" alone, since they stop every other test of its process too. One whose player cannot hold its own process leaves out "a process that stands still", and one that sends no Ping may leave out both that one and "a statement that takes long to send". The same goes for "a process that stands still as another server takes over", and one that sends no Ping leaves out the four in which `a` falls silent, the ones with `(silent)`.

One thing a client tests itself, since no server can order its steps: the client ends the [opening](../Clients/server-groups.md#pools-and-watches) of a call because its server became `Suspect`, and the server is `Up` again before the call goes on. The call then succeeds on a new connection to that server. It fails neither with a cancellation nor with an error of the server, no failure is held against either, and it is not given the connection that was ended.

A server answers `SHOW` only when it asks for the transaction its `BEGIN` named, with an `AGE` that is long enough and a `WAIT` of at most 5 s and of the settling time. With `needsNoWait` it also takes one without a `WAIT`. It refuses any other with a `User` error, so the outcome stays unknown and the scenario fails.

A server sends a frame named after `STATEMENT_DRAINED` only when the `Connect` asked for `StatementDrained`, and otherwise leaves it out.

A server writes Connect-Ok with its report when the `Connect` asked for `ServerGroup`. No connection to any server is open once the pool is closed. A client passes when every scenario gives what it says.
