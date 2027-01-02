# Client conventions

Count on the same behaviour from a Mnemic client in every language, wherever your application could tell the difference.

What an application can count on, in any language:

- A connection URL that works with one client works with every client, and so does a fingerprint copied from the server's log ([connection URLs](#connection-urls), [certificate fingerprints](#certificate-fingerprints)).
- [Several servers](server-groups.md) — **Enterprise.** A client given the addresses of a cluster finds the server that takes writes, follows it when another takes over, and sends reads where the application says. Only the servers need Mnemic Enterprise.
- Opening a connection, the TLS handshake, the heartbeat, the pool and transaction retries start from the same values ([defaults](#defaults)).
- A transaction function runs again on the same failures, and never after a `COMMIT` whose outcome is unknown ([retrying transactions](#retrying-transactions)).
- A cancelled write that completed is reported with its outcome, never as cancelled ([cancellation](#cancellation)).
- A session starts with the session parameters the application gives, on every server that takes them, and a pooled connection's reset returns to them ([session parameters at connect](#session-parameters-at-connect)).
- A pooled connection comes back with nothing left of the last user's session, and a lease given back sends nothing more ([connection pools](#connection-pools)).
- A subscription delivers its notifications in the order they arrived, and ends in the same three ways ([subscriptions](#subscriptions)).
- Spans and metrics carry the same names and attributes ([telemetry](#telemetry)).
- Rows decode into an application's own types by the same rules, and every code generator takes the same options ([decoding rows into models](#decoding-rows-into-models), [code generation](#code-generation)).

The rest of this page states each convention exactly, as a client implements it. Each links the page that owns the rule, which a client follows as written there.

## Connection URLs

A client reads a connection URL by the grammar of [URLs](../Protocol/connection.md#urls):

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

| Part | What a client reads |
|---|---|
| Scheme | `tcps` for TLS or `tcp` for plain TCP, in any case. |
| User information | A user name, never empty, and after its first `:` a password, both percent-decoded. Without it, the client takes its credentials another way. |
| Host | A host name, an IPv4 address, or an IPv6 address in brackets in any RFC 4291 text form (`[::1]`, `[::ffff:192.0.2.1]`), without a zone. The client races the addresses a host name resolves to, as RFC 8305 has it: IPv6 and IPv4 take turns, and the next attempt starts when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used and the others are closed. A platform whose socket resolves the name and chooses its address itself does that for it. |
| Port | 1 to 65535, and 5150 when left out. |
| Several addresses | Up to 64 of a host and a port, separated by commas, of servers that hold the same data ([several servers](server-groups.md#connect-to-several-servers)). |
| Database | An empty path, or one percent-decoded segment, sent as it decoded, including any white space around a name. |
| `fingerprint` | On a `tcps://` URL alone, a query parameter given at most once, named in lower case: the server certificate's [fingerprint](#certificate-fingerprints), percent-decoded, 64 hexadecimal digits in either case with an optional `:` between two pairs. |
| `reads`, `staleness`, `direct`, `group` | Which server a declared read goes to, how old its data may be, whether the client stays on the one address given, and the only server group it accepts ([several servers](server-groups.md#connect-to-several-servers)). Each at most once, in lower case. |
| `set.<name>` | On either scheme, up to 64 query parameters, `set.` in lower case: each a required [session parameter at connect](#session-parameters-at-connect), its name after `set.` and its value after the first `=`, both percent-decoded. A `+` is a plus sign, not a space. |

A client refuses, before it opens a connection, a URL that breaks the grammar:

- a query parameter that is none of `fingerprint`, `reads`, `staleness`, `direct` and `group` and does not begin with `set.`, such as `?timeout=5`, `?SET.x=1` or a `?` with nothing after it;
- a `set.` parameter without `=`, with an empty name, a name over 127 bytes, a name with a character other than an ASCII letter, a digit, `_` and `.`, or a value over 4,096 bytes, a name another gives too without regard to case, and more than 64 of them;
- a value of `reads`, `staleness`, `direct` or `group` that is none of theirs, more than 64 addresses, an address given twice, and `direct=true` beside several addresses;
- a `fingerprint` parameter given twice, more than one fingerprint beside a single address, a fingerprint that is not 64 hexadecimal digits with an optional `:` between two pairs, and a fingerprint on a `tcp://` URL, which has no TLS to check it;
- a fragment, a second path segment, an empty user name (`tcp://:pw@host`), a zone, a malformed percent-encoding, and decoded text that is not UTF-8.

A URL whose database is empty or holds only [white space](../Protocol/framing.md#white-space), by Unicode's White_Space set, including a no-break space or an ideographic space alone, opens a [server-level connection](../Protocol/connection.md#server-level-connections). A client tests that with the White_Space set exactly ([white space](#white-space)). The conformance kit's [`urls.json`](../Protocol/conformance.md#urlsjson) holds URLs to check both against, with the parts each reads as and the rule each refused one breaks: fingerprints in every spelling the grammar allows and in the spellings it refuses, and databases of each kind of white space, and of characters that are none.

## TLS

A client sends the URL's host as the TLS server name, and none for a host that is an IP address ([transport](../Protocol/connection.md#transport)). It refuses TLS options given with a `tcp://` URL before a socket opens, since a plain connection has no TLS to apply them to, rather than ignoring them. A certificate it refuses is refused with the reason: a fingerprint it was not given names the fingerprint the server presented and the one it expected. It checks a certificate's revocation with what its platform can check without an added dependency, online by default, and refuses a certificate its platform reports revoked. Its guide says exactly what that is on each platform it runs on: what is checked, which statuses refuse a certificate, and what a status the platform cannot determine does. A certificate validated through its chain to an authority is checked along that chain. A certificate trusted by its fingerprint is checked only against the chain the server presents, since a fingerprint names no authority to ask. A platform that checks less, or nothing at all, meets this rule once the guide says so.

### Certificate fingerprints

A server that runs its own certificate is trusted by its fingerprint: the SHA-256 of the DER bytes of the certificate's `tbsCertificate.subjectPublicKeyInfo`, as the certificate encodes them (RFC 7469, section 2.4). A client accepts the certificate whose fingerprint it was given, compared as 32 bytes, while the current time lies within the certificate's validity period and no revocation check reports it revoked. The fingerprint takes the place of the authority and the host name, and the client accepts no other certificate.

A client takes the bytes it hashes from the certificate the server presents, by walking the certificate's DER to its `subjectPublicKeyInfo`. It never re-encodes the key, which a library may write otherwise: an RSA key's AlgorithmIdentifier without its NULL, or a curve given by explicit parameters, hashes as the certificate writes it. The kit's [`fingerprints.json`](../Protocol/conformance.md#fingerprintsjson) holds certificates with such encodings, each with its fingerprint.

A client meets this rule for every key its platform's TLS library reads, and its guide's connecting page lists the keys that library refuses before any fingerprint is compared, each with the message it fails with.

One grammar reads every fingerprint a client is given, in its options, in a URL's `fingerprint` parameter after percent-decoding, and in `MNEMIC_TLS_FINGERPRINT`: 64 hexadecimal digits in either case, with an optional `:` between two pairs, and nothing else. A space, a leading or trailing `:`, two `:` in a row and a `:` inside a pair are refused, before a socket opens.

| Given | What the client does |
|---|---|
| A fingerprint in the URL alone, or in the options alone | Trusts the server by that fingerprint. |
| The same fingerprint in both, in any spelling | Trusts the server by that fingerprint. |
| Fingerprints in both that name different bytes | Refuses to connect, before it opens a socket. |
| A fingerprint, in the URL or the options, beside a certificate check of the application's own that the options take | Refuses to connect, before it opens a socket, since each would decide alone which certificate to trust. |

Command-line tools, such as a code generator ([code generation](#code-generation)), read `MNEMIC_TLS_FINGERPRINT` when no option gives a fingerprint, and it then counts as the option. A client library reads no environment variable.

A server renews its own certificate over the same key, so the fingerprint a client was given goes on working through every renewal, as an SSH host key does. A rotation to a new key, or a certificate the operator supplies, changes it ([certificate fingerprints](../security.md#certificate-fingerprints)).

## Defaults

A client starts from these values, which its application may change. Each is the .NET client's.

| Setting | Default |
|---|---|
| Opening a TCP connection | Fails after 5 seconds in total, for resolving the host's name and trying every address it resolves to. |
| The TLS handshake | Fails after 10 seconds. |
| The Connect answer | Fails after 30 seconds, the server's own [authentication deadline](../Protocol/connection.md#authentication), and the connection closes. |
| Heartbeat | A Ping once the connection sent nothing for 20 seconds ([heartbeat](../Protocol/connection.md#heartbeat)). |
| Cancellation grace | 5 seconds for a cancelled request's terminal frame, then the connection closes ([cancellation](#cancellation)). |
| Rows held after a cancel | 1 MiB, counted over the bodies of the row frames received and still undelivered, until the terminal frame ([cancellation](#cancellation)). |
| Unread notifications | At most 1,024 held for the application to read. A client that hands each notification to a handler on the connection's reader, as the .NET client does, holds none ([subscriptions](#subscriptions)). |
| Pool size | 16 connections in each pool, which a client that keeps its pools itself, as the .NET client does, keeps for each address, database, user, password, TLS settings and session parameters. |
| Pool idle time | A connection idle for 5 minutes is closed, checked every 60 seconds. |
| Pool wait | An open that finds every connection leased waits 10 seconds, then fails with `PoolExhausted`. |
| Pool probe | A reused connection that read no frame in the last 500 ms is probed with a Ping, and replaced when no Pong answers within 2 seconds. |
| Pool reset | A connection given back with session state is reset, and closed when no Reset-Ok answers within 5 seconds. |
| Transaction retries | 5 attempts, waiting a random time from zero up to 20 ms after the first failure, doubling to at most 1 second ([retrying transactions](#retrying-transactions)). A pool with several servers counts only those that met a conflict or a lack of resources, and goes on for 15 seconds while the servers change ([how often](server-groups.md#how-often-it-is-sent-again)). |

A pool that opens a new connection for a lease is bounded by the first three together: opening the TCP connection, its TLS handshake and the Connect answer.

A client whose platform resolves a host's name only through a call it can neither bound nor stop waiting for, so that a lookup that hangs holds the opening past the first row's 5 seconds, meets that row once its guide says exactly what the timeout bounds on that platform.

## Retrying transactions

A client that offers a function running a transaction, and running it again when it fails, retries as the failure that decides the attempt says:

- on an error of a retryable class only, `Transient`, `Conflict` and `ResourcePressure` ([classes](../MqlReference/errors.md#classified-error-surface));
- on a new connection, on the end of its connection before its `COMMIT` was written, including a [SessionTerminated](../Protocol/push.md#sessionterminated) or [SessionEnded](../Protocol/push.md#sessionended) notice that failed a statement or the `COMMIT`.

A session that ends rolls its transaction back, and the notice fails only requests the session never started, so nothing of it committed ([session termination](../Protocol/connection.md#session-termination)). It never retries on any other class, and never retries a transaction whose `COMMIT` has an unknown outcome, because the connection ended after the `COMMIT` was written and before its answer arrived, or because the answer says so, whatever its class ([unknown commit outcomes](#unknown-commit-outcomes)): that `COMMIT` may have committed. An answer to `COMMIT` that is a success always means the transaction committed, and every `COMMIT` that commits nothing is an error ([pipelining and transactions](../Protocol/requests.md#pipelining-and-transactions)).

One failure decides whether an attempt runs again, and where. It is the first failure of a statement the client sent inside the function. That is an error the server answered, a statement's even when the function caught it, since a statement that fails makes the transaction abort-only. Or it is the connection ending under the statement, before its answer or while its rows arrive, including a SessionTerminated or SessionEnded notice that failed it, since the session's end rolled the transaction back. Without one, the failure that ended the attempt decides: its `BEGIN TRANSACTION`'s, the function's own or its `COMMIT`'s. A client that asks for [`LostTransactionRefusal`](../Protocol/connection.md#features) reads a transaction the server lost for a cause that may pass as a retryable failure of the statement after the loss. Without it, that statement fails with `TX_ABORTED`, which runs nothing again.

A statement the client never sent failed on the client's side and aborted nothing, and why the client refused it says what its failure is. One it refused for what it holds, such as a value outside its type's range, is the function's own failure when the function throws it, and nothing when the function catches it. One it refused because the connection had already ended, including by the SessionTerminated or SessionEnded error a client fails every later request with ([session termination](../Protocol/connection.md#session-termination)), reports that end: it decides as the connection's end when the function throws it, and is nothing when the function catches it. A client tells the two apart by why it refused the statement, never by whether the connection had ended when the function sent it.

The deciding failure says what follows:

- an error of a retryable class runs the attempt again, on the same connection, or on another where the connection ended after it;
- the connection's end before the `COMMIT` was written runs it again on another connection;
- any other failure runs nothing again, also when the connection ended after it. The failure of a statement its caller [cancelled](#cancellation) is one, whatever answered the statement: an error of a retryable class or the end of the connection too. It is one also when nothing answered it and the client closed the connection as its grace ran out. The caller stopped the work, so only the caller starts it again.

A function may end its transaction itself, by a `COMMIT` or a `ROLLBACK` it sends as a statement or, where the client gives its handle one, by the handle's own. The transaction is over once a statement of the function succeeds, before any of its statements failed, and its answer reports a session that holds no transaction ([session state](../Protocol/requests.md#session-state)). What the function did is then done: the client sends no `COMMIT` and no `ROLLBACK` of its own, returns what the function returned or raised, and runs nothing again, whatever failed after it and also when the connection ended. A `COMMIT` of the function's own that was written and never answered may have committed, so it runs nothing again either. A client tells that statement by [its first word](#a-statements-first-word). A client may refuse the commit and the rollback of a handle it gives a transaction function, before it sends anything, or give that handle neither.

So a pool, or any client that can open another connection, reruns an attempt on another connection only as its deciding failure says, and a client that has no other connection to run it on reports the failure instead.

With one server, every attempt counts among the [five](#defaults). A pool that follows several servers counts only those that ended in a `Conflict` or a `ResourcePressure`. An attempt that ended because its server changed or went away has a time in place of a number ([how often it is sent again](server-groups.md#how-often-it-is-sent-again)).

A client ends a failed attempt with `ROLLBACK` only while the session holds its transaction, as the [session state](../Protocol/requests.md#session-state) of the answer it read last reports: a refused `COMMIT` already ended the transaction ([pipelining and transactions](../Protocol/requests.md#pipelining-and-transactions)), and a session that ended before any `ROLLBACK` was written, its connection closed or a SessionTerminated notice read, rolled it back. The client sends no `ROLLBACK` then, and that is not a failed `ROLLBACK`: the attempt ends as its deciding failure says.

A `ROLLBACK` lost with its connection is not a failed one either. Its connection ended before the answer came, or a SessionTerminated or SessionEnded notice failed it, or the client closed the connection since no answer came. No `COMMIT` was written, and the end of the session rolls the transaction back, whether the `ROLLBACK` ran or not. So the attempt ends as its deciding failure says, on another connection, with one server as with several. The client reports that failure alone, and nothing of the `ROLLBACK`. A batch whose `ROLLBACK` is lost so ends as what stopped it says.

A `ROLLBACK` answered with an error stops the retries, whatever failure decided, since the session may still hold the transaction. The client closes the connection, whose end rolls the transaction back, and reports the attempt's failure with the rollback's attached, the two together in its language's way: grouped or joined with the attempt's first, the rollback's suppressed in the attempt's, or one error that holds both and names the attempt's first. [`ROLLBACK_CLEANUP_FAILED`](../MqlReference/errors.md#rollback_cleanup_failed), from that `ROLLBACK` or from any statement of the attempt, always stops it: the database refuses ordinary statements until it is reopened ([health](../MqlReference/health.md)).

The error a client returns when a `ROLLBACK` after an attempt's failure is answered with an error answers, as the attempt's failure would, with that failure's class, code and whether it is retryable, and the rollback's failure stays reachable from it. Each language may use its own idiom, such as an exception group, a cause chain or a suppressed exception, as long as asking the returned error for its class and code gives the attempt's. The same holds for a transaction the application runs by hand. A client may write the `ROLLBACK` after a failure it holds, at a commit that finds one of the transaction's statements failed or at the end of a block that receives the failure which ended it. When that `ROLLBACK` fails, the client closes the connection and returns the failure the same way. Nothing of such a transaction runs again, so there a `ROLLBACK` lost with its connection is reported too.

## Unknown commit outcomes

A commit's outcome is unknown when the client cannot tell whether it committed: running its work again may apply it twice, and dropping it may lose it. A client reports such a failure as an error of its own kind, which names the transaction that may have committed and is still the error it was answered with, with the same class and code, so code that decides by the code goes on deciding so. A client reports these always:

- an Error the server marked with the transaction it left in doubt, which a request asks for with `ExecuteMql` flag `0x08` ([flags](../Protocol/requests.md#flags)), a statement's, an autocommit write's or a `COMMIT`'s;
- a `COMMIT` of a transaction it began answered with [`COMMIT_OUTCOME_UNKNOWN`](../MqlReference/errors.md#commit_outcome_unknown), named by the transaction its `BEGIN TRANSACTION` returned. A batch may hold several transactions, and [its own rule](#batches) says which one is named.

It reports these only when the application asks for them, since a client of the 1.0 releases reports the connection's failure there, and a caller catching that failure would stop catching it. A pool that follows [several servers](server-groups.md#what-is-sent-again) needs no asking and always reports them, a batch's `COMMIT` too:

- a `COMMIT` written whose answer never came, named by the transaction its `BEGIN TRANSACTION` returned;
- an autocommit statement written whose answer never came, or broke off among its rows, named by the transaction its request named. It makes no difference whether the application gets those rows all at once, as they arrive or not at all. The rows it was handed stay handed over.

The class and code of those two are `Cancellation` and `COMMIT_OUTCOME_UNKNOWN`, the server's for a commit it cannot know, and the connection's failure is kept as their cause. A client that reports them sets flag `0x08` on every request, including a batch's. It names a fresh transaction (flag `0x10`, [named transactions](../Protocol/requests.md#named-transactions)) for every statement it sends while the session holds no transaction, joined transaction or migration, as the answer it read last reports it, and no other request of the client is still unanswered. An unanswered request, such as a `BEGIN TRANSACTION` or a `COMMIT`, can change what the session holds before the statement runs, and a named statement the session runs inside a transaction is refused and ends it.

It names none for the `BEGIN TRANSACTION` it sends itself, which commits nothing, so a connection that ends under it is still one to run the transaction again for on a new connection. The `COMMIT` of a transaction begun by hand names none of its own either, also when statements of the application had ended that transaction. Nothing would commit under that name, though the work is saved. A client never reads a statement's text to decide, so a read sent on its own is named too, and reported unknown when its connection ended before its answer. No commit carries that id.

A server of the 1.0 releases refuses either flag with `MALFORMED_REQUEST`, so a client sets them only when the application asks.

A cancelled request whose answer says its commit's outcome is unknown is reported as unknown, never as the cancellation the caller asked for, which says that nothing took effect. A transaction function never runs its work again after an unknown outcome, whatever the answered class, and a client's test of whether a failure is retryable says no.

On a server without a commit participant, the transaction id in an unknown outcome is for correlation and logs: no row carries it, and the server keeps no record of the ids ([a commit whose outcome is unknown](../MqlReference/transactions.md#a-commit-whose-outcome-is-unknown)). To learn whether the write took effect, check your data by an idempotency key of your own.

In .NET, the error is `TransactionOutcomeUnknownException` and the application asks with `DatabaseOptions.ReportUnknownCommitOutcomes` ([.NET transactions](DotNet/transactions.md#unknown-commit-outcomes)). In Go, the error is `*mnemic.TxOutcomeUnknownError` and the application asks with the `Config`'s `ReportUnknownCommitOutcomes` ([Go transactions](Go/transactions.md#unknown-commit-outcomes)). In Python, the error is `mnemic.TransactionOutcomeUnknownError` and the application asks with `report_unknown_commit_outcomes` ([Python transactions](Python/transactions.md#unknown-commit-outcomes)). In TypeScript, the error is `MnemicTransactionOutcomeUnknownError` and the application asks with `reportUnknownCommitOutcomes` ([TypeScript transactions](TypeScript/transactions.md#unknown-commit-outcomes)). In Java and Kotlin, the error is `TransactionOutcomeUnknownException` and the application asks with `ConnectionOptions`' `reportUnknownCommitOutcomes` ([Java transactions](Java/transactions.md#unknown-commit-outcomes)). In Rust, the error is `Error::TransactionOutcomeUnknown` and the application asks with `Config::with_unknown_commit_outcomes` ([Rust transactions](Rust/transactions.md#unknown-commit-outcomes)). In PHP, the error is `TransactionOutcomeUnknownException` and the application asks with `ConnectionOptions`' `reportUnknownCommitOutcomes` ([PHP transactions](PHP/transactions.md#unknown-commit-outcomes)).

## Statements from templates

A client that builds a statement from a template, text with values in it, sends each value as a parameter and writes it in the text as `@p1`, `@p2` and so on, numbered from 1 in the order the values appear, the names `db.query.text` then shows. The numbering skips every `@pN` the template's own text already uses, so a template combines with named parameters of the application's own, `@p2` among them. A client reads the template's own text by the lexer's rules: a `[` opens a name, an element marker or an array as [square brackets](../MqlReference/syntax.md#square-brackets-names-and-arrays) describes, and a value stands in the text where a parameter does. So a template may place values inside an array literal, and a name holding `'` or a doubled `]` hides no parameter after it.

## A statement's first word

A client that decides anything from a statement's first word, as the [telemetry](#telemetry) operation name does and as a check that a statement given to subscribe begins with `SUBSCRIBE` does, passes over what the lexer passes over before a statement's first token and nothing else:

- the [white space](../MqlReference/syntax.md#white-space) MQL skips, U+0020 and U+0009 to U+000D alone;
- `--` line comments, each ending at a line feed or a carriage return ([comments](../MqlReference/syntax.md#comments));
- nested `/* */` block comments.

A statement that begins with any other character, including any other white space such as U+00A0, U+2028 or U+3000, begins with no word, and the server refuses it there. The word begins with an ASCII letter or `_`, is read in any case, and ends at the first character that is not an ASCII letter, digit or `_`, as MQL ends a keyword, so `SUBSCRIBED` and `SUBSCRIBE1` are not `SUBSCRIBE`.

## White space

A client reads white space by one of two rules, each where its owner says:

- **Statement text.** A reader of MQL text that does not parse it skips the six characters MQL skips before and between tokens, U+0020 and U+0009 to U+000D, and comments, and reads any other character, including any other white space, as a token of its own, as [white space in MQL](../MqlReference/syntax.md#white-space) says. The readers are these:
  - the reader of [a statement's first word](#a-statements-first-word);
  - a template's reading of its own text ([statements from templates](#statements-from-templates));
  - the rule for what a `[` opens, which looks past these six after a `:` but past no comment ([square brackets](../MqlReference/syntax.md#square-brackets-names-and-arrays));
  - the split of a script into statements and the trim of a statement before it is sent.
- **Text a page calls blank.** Text that is empty or holds only white space is judged by Unicode's whole White_Space set and nothing else ([white space](../Protocol/framing.md#white-space)):
  - a URL's database, which opens a server-level connection when it is blank ([connection URLs](#connection-urls));
  - a generator's `--database` and `--namespace`, which are malformed then ([code generation](#code-generation));
  - a name a client writes into a statement, which is never white space alone ([characters in a bracketed name](../MqlReference/syntax.md#characters-in-a-bracketed-name));
  - a Connect-Ok's server version and a result schema's names ([names](../Protocol/result-schema.md#names)), which a client's parser refuses when they are blank.

  A client tests these with that set exactly, not with its language's own space test, which may add U+001C to U+001F or U+FEFF, or leave out U+0085, U+00A0, U+2007 or U+202F.

No page calls a user name or a password blank: a URL refuses only an empty user name, and a client sends the user name and the password as the URL or the application gives them, including white space.

## Batches

A client that runs a list of statements as one batch, in one transaction ([pipelining and transactions](../Protocol/requests.md#pipelining-and-transactions)), returns an empty list for an empty batch and sends nothing for it, not even its `BEGIN TRANSACTION`. Its telemetry still reports the batch, as one of size 0 ([telemetry](#telemetry)). A pool leases no connection for an empty batch, so it returns the empty list, a success, also when the application closed it or no connection would come within its wait. A lease the application gave back refuses an empty batch, as it refuses every statement ([telemetry](#telemetry)).

A batch's error says that nothing of it committed but what its statements [commit by themselves](server-groups.md#what-is-sent-again), so a batch whose last `COMMIT`, the one the client sends, has an outcome the client cannot know never reports it as the batch's error or as a cancellation:

- an outcome a client always reports as unknown, and one the application asked it to, is reported as a transaction's `COMMIT` reports it, named by the transaction that `COMMIT` was sent into ([unknown commit outcomes](#unknown-commit-outcomes));
- a `COMMIT` written and never answered, where the application did not ask or no transaction can be named, is reported as the connection's failure, an error of the kind any other request gets there. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice.

### Batches that end their transaction themselves

The statements of a batch may end its transaction with a `COMMIT` or a `ROLLBACK` of their own and begin another with `BEGIN TRANSACTION`. A statement whose [first word](#a-statements-first-word) is `BEGIN`, `COMMIT`, `ROLLBACK`, `JOIN` or `ABORT`, in any case, is a **boundary**, so `BEGIN MIGRATION` and `ABORT MIGRATION` are boundaries too. A batch without one is sent in about three round trips, as [the protocol describes](../Protocol/requests.md#pipelining-and-transactions). In a batch with one:

- **A boundary waits.** The client sends it only once every statement before it succeeded, and nothing behind it before it succeeded itself. A failed read leaves its transaction committable, so a `COMMIT` already written behind one would save the statements before the failure, which the batch's error says are not saved.
- **Outside a transaction the statements go one at a time.** The client sends statements without waiting for each answer only while the last answer's [session state](../Protocol/requests.md#session-state) reports a transaction the session began. With none, each statement commits by itself, so none may run behind one that failed. A joined transaction and a migration go one at a time too.
- **A list that ended its transaction itself gets no `COMMIT` of the client's.** That holds when the last boundary is a `COMMIT`, a `ROLLBACK`, a `COMMIT MIGRATION` or an `ABORT MIGRATION`, and its own answer reports no transaction, no joined transaction and no migration. The batch is then a success with the answers of its statements, as `INSERT`, `COMMIT`, `BEGIN MIGRATION 0`, `ABORT MIGRATION` is. Every other batch whose statements all succeeded gets its `COMMIT`, also when the last answer reports no transaction, since its refusal is how the client learns of a transaction the server ended.
- **A batch ends only what it began.** On a connection that several callers share, another caller may begin a transaction behind a `COMMIT` of the batch, or before a `BEGIN TRANSACTION` of the batch, which the server then refuses. The client sends neither a `COMMIT` nor a `ROLLBACK` into that transaction. A statement of the batch behind its own `COMMIT` can still run inside it, and is then saved or undone with it. So a batch that ends its transaction itself runs on a connection or a lease of its own.
- **What succeeded stays saved.** Once a `COMMIT` among the statements succeeded, or a statement sent with no transaction open, whatever stops the batch later is the batch's error, unless it leaves a `COMMIT` in doubt, which is reported as such. The error has the position the batch stopped at, the number of statements for the last `COMMIT`, and the answers before it. A cancellation or a timeout is its cause, where a batch that saved nothing so ends with the cancellation alone. The client never reports such an error as one to try again, whatever its cause, since the whole batch run again would save the same work twice.

A statement that commits beside the open transaction, such as `GRANT`, is no boundary, and its success does not change how the batch's failure is reported.

The transaction a batch began with is not always the one its last `COMMIT` is sent into. A server asked about the first would say that it committed, though the batch's last statements are not saved. So the client goes by the answers it has read:

- **The last `COMMIT`**, sent once every statement is answered, is named by the transaction the session holds by then. That is at first the one the batch's own `BEGIN TRANSACTION` returned. An answer whose [session state](../Protocol/requests.md#session-state) reports no transaction the session began leaves none, and a later answer that names a transaction the session began puts that one in its place. When none is left, the outcome names none, and never an earlier one. What the server says of the named transaction speaks of that one alone. When it did not commit, the work of an earlier `COMMIT` among the statements is saved all the same, so an application does not run the whole batch again for that answer.
- **A `COMMIT` among the statements**, written and never answered, is reported as that failure of the connection and names no transaction, also where the application asked and on a pool that follows several servers. The statements behind it were never sent, so what became of its transaction does not tell what became of the batch.
- **A connection that ends with every `COMMIT` written so far answered** leaves no `COMMIT` in doubt. The batch's error names the statement it stopped at, its cause is the connection's failure, and the answers it holds tell which `COMMIT` among the statements took effect. A statement sent with no transaction open commits by itself, so when the batch stopped at one, that statement may be saved although its answer was lost.
- **An error the server answered to a `COMMIT` among the statements** is that statement's, also one marked as unknown. The batch's error holds it at that statement's position, and the transaction it names is the one that `COMMIT` was sent into.
- **A statement of a batch** gets no name of its own with flag [`0x10`](../Protocol/requests.md#named-transactions), also when it is sent with no transaction open.

A batch's timeout or cancellation covers its `COMMIT` too, where the client gives a batch one. A last `COMMIT` that still succeeds makes the batch a success. When the client closes the connection because a `COMMIT` got no answer in time, the last one or one among the statements, the outcome of that `COMMIT` is reported as above. Where the language itself ends the call, as Python does with a cancelled `asyncio` task, the call ends as the language says.

## Cancellation

A client that cancels a request reads the request's answer to its end and reports what the [cancellation](../Protocol/requests.md#cancellation) table says: a write that completed is reported with its outcome, never as cancelled. A drain of the database's statements can stop the statement as its caller cancels it and answer the retryable [`STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained) or [`CATALOG_PUBLICATION_RETRY`](../MqlReference/errors.md#catalog_publication_retry) in place of `CANCELLED`, and a server plugin that ends the session can answer [`SESSION_ENDED`](../MqlReference/errors.md#session_ended). The statement stopped without an outcome of its own either way, so a client reports such an answer to a request its caller cancelled as that cancellation, never as an error to retry. A [SessionTerminated](../Protocol/push.md#sessionterminated) or [SessionEnded](../Protocol/push.md#sessionended) notice that fails a request its caller cancelled is that cancellation too, since the session never ran the request to an outcome. Until the terminal frame it holds the rows that arrive only up to its row bound, counted over the bodies of the row frames it received and has not delivered, and closes the connection when they pass it, reporting the outcome as unknown. It waits a bounded grace for that answer, and closes the connection when the grace runs out, since it then cannot know what the statement did.

A client that hands an answer's rows to the application as they arrive leaves the rows it handed over delivered when an Error ends the answer, and reports the Error at the application's next read of the rows ([answers](../Protocol/requests.md#answers)).

A request whose caller stops waiting for it without cancelling it, as an abandoned promise does, is still read to its terminal frame, in the background and within the cancellation grace, so the connection stays usable, and its outcome is lost to the caller. In a language where dropping a future is how a task is cancelled, as in Rust, the drop cancels the request, which the client then settles as any other cancellation. A client's guide recommends an explicit timeout or cancellation for a write whose outcome matters.

## Session parameters at connect

An application may give the session parameters a session starts with, each a name, a value and whether it is optional. The server holds them as the session's baseline, which `SET` overrides and a reset returns to ([ConnectWithSessionParameters](../Protocol/connection.md#connectwithsessionparameters)). A client:

- Sends a `ConnectWithSessionParameters` only when it is given at least one parameter, and otherwise the `Connect` it always sent.
- Writes the parameters in ascending order of their names. Each name is folded by the rule of [names](../Protocol/result-schema.md#names), the folded names compare code point by code point, and a name comes before every longer name it begins. So `slow_query_threshold` comes before `Zeta.unknown`, though byte order puts `Z` first.
- Refuses, before it opens a socket, two names that are the same without regard to case, more than 64 parameters, an empty name, a name over 127 bytes and a value over 4,096 bytes. It refuses too a name with a character other than an ASCII letter, a digit, `_` and `.`, and parameters that do not fit the 16 383 bytes of a `Connect` beside the database name and the credentials.
- Reads a URL's `set.` parameters as required parameters, and refuses before it opens a socket a name its options give too with another value or as optional, as it refuses two fingerprints that name different keys.
- Where it reads the URL into a configuration the program then changes, as Go's `Config` and Rust's are, holds the URL's parameters there, and lets the program change them as it changes the URL's database.
- Goes on as [servers without ConnectWithSessionParameters](../Protocol/connection.md#servers-without-connectwithsessionparameters) says when a server predates the request, and remembers nothing of that server.
- Gives every connection of a pool the pool's parameters, which are part of what keeps pools apart ([connection pools](#connection-pools)).

A value one operation needs is set with `SET` on the session that runs it, and a reset returns it to the value the connect gave. A session parameter is never a credential. Its value shows in `SHOW`, in a pool's identity and in the audit record of a `SET`, so an application puts no secret in one.

## Statement answers

A server's plugins can set values on the answer to a statement, which the server sends in a [StatementAnnotations](../Protocol/requests.md#statementannotations) frame to a session that asks for them. A client:

- Asks for `StatementAnnotations` in every `Connect`, beside the other [features](../Protocol/connection.md#features) it asks for, and connects again without them when a server of 1.0 refuses them.
- Hands each answer to the application: the .NET client raises `RemoteClient.StatementAnswered`, and every other client hands them to a callback given at connect. It reports each statement it sent whose answer arrived once, with the statement's text, whether the answer reports success, and the values by name. Its own statements count, a transaction's, a batch's and a subscription's among them. The values are empty when none came, never missing.
- Reports the answer as it reads its terminal frame, before the caller sees the answer end, so a value the application's next statement needs is there when the call returns.
- Reports nothing for a statement whose connection ended before its answer, and lets nothing a handler throws fail the answer, whatever its language lets a handler throw.
- Holds no lock of the connection while the handler runs, and lets a handler that does not return hold up nobody past a timeout or a cancellation of their own, beyond the thread, the fiber or the event loop the handler runs on. An answer that arrived then goes to the caller that stopped waiting for the handler.
- Refuses a request the handler makes on the connection that calls it, where the handler would wait for its answer and nobody reads the connection until the handler returns, and the client can tell who asks. The handler notes what the answer says and returns.
- Faults the connection on a StatementAnnotations it did not ask for, or one out of place, as on any frame that breaks its [answer](../Protocol/requests.md#answers).

## Connection pools

A pool holds connections of one address, database, user, password, TLS settings and session parameters: a pool the application makes opens every connection with the settings it was made with, and a client that keeps its pools itself keeps one for each set of settings, so no lease ever gets a connection opened with settings other than its own. A client leases a pooled connection to one user at a time and gives every lease these guarantees:

- A connection whose answers reported a nonzero [session state](../Protocol/requests.md#session-state) byte since its last Connect or reset returns to the pool only through a [ResetSession](../Protocol/connection.md#resetsession) that succeeded, which returns each session parameter to the value the pool's connect gave. A reset that fails or does not answer in time closes it at once.
- A connection given back while a request on it still awaits its terminal frame is closed, so nothing one user sent reaches the next.
- A reused connection is probed with a [Ping](../Protocol/connection.md#heartbeat) before it is leased, unless it read a frame from its server a short while before, and is replaced when no Pong answers in time.
- A connection that faulted, read [SessionTerminated](../Protocol/push.md#sessionterminated), [SessionEnded](../Protocol/push.md#sessionended) or the end of its stream, or used up its [request identifiers](../Protocol/requests.md#request-identifiers) is never leased again.

A lease is a handle of its own beside its connection, and gives out no handle to the connection. Whatever the application does with the connection it does through the lease, so no reference to the connection outlives the lease. The lease runs statements, transactions, transaction functions, batches and subscriptions, pings and resets the connection, and reports the session's state, whether the session holds state the pool resets when the lease comes back, the database, the schema level and the server's release. Once the application gave the lease back, the lease refuses each of these before sending anything, a statement as `Refused` ([telemetry](#telemetry)), since its connection may already be the next holder's. What it still answers is whether it can run anything, which it then cannot. A transaction made through a lease, begun on it or run on it by a transaction function, ends with the lease, so nothing of it reaches that connection afterwards:

- Giving back a lease whose transaction is open rolls the transaction back: the pool's reset on the connection's return rolls the session back with it, or, when a request on the connection still awaits its terminal frame, the pool closes the connection, and the session's end rolls it back.
- From then on the transaction's handle sends nothing, whether or not its connection ended meanwhile. It refuses each statement and its `COMMIT` before sending them, each an operation of its own, with a span and a duration, whose `error.type` is `Refused`, a statement on a handle the application finished. Its `ROLLBACK`, whose work the reset already did, sends nothing, records no operation and reports what the `ROLLBACK` of a transaction that already ended reports. A handle closed, dropped or collected after the lease was given back sends no `ROLLBACK` either, and a handle that tells whether its transaction is open tells that it ended.
- A batch or a transaction function running on the lease when the application gives it back sends nothing more on its connection either: what it would send next, a statement or its `COMMIT`, is refused as above, and no `ROLLBACK` is sent. A batch that would send a statement or its `COMMIT` fails with that refusal. A transaction function runs no further attempt, since the lease has no connection to run one on, and reports the failure that decides its attempt ([retrying transactions](#retrying-transactions)), as a client that has no other connection does. Giving the lease back also detaches the connection from what the client keeps of the transaction, the batch or the function, so none of the next holder's statements counts as theirs, and the next holder may begin a transaction of its own while they settle.

Giving a lease back is atomic with every request made through it. That covers the lease's own requests and those of a transaction, a transaction function, a batch or a subscription made through it, including a `COMMIT`, a `ROLLBACK`, an `UNSUBSCRIBE`, a ping and a reset, also one another thread sends while the lease is given back. Whether the lease is still held is decided in one step with handing the request to the connection, a step that giving the lease back never splits. A request handed over before the giving back took the connection back is the releasing holder's, which the pool finds answered, or finds awaiting its terminal frame and closes the connection under. A request that comes after it is refused before it is handed over, as `Refused`, and never reaches the connection, and a `ROLLBACK` refused so reports what the `ROLLBACK` of a transaction that already ended reports. Giving a lease back waits for a handing over under way, never for an answer.

A client whose language keeps a transaction, a batch and a transaction function from outliving the lease they run on, so that a program giving the lease back while one of them lives does not compile, meets these rules by that. A client whose tasks take turns, so that nothing else runs between deciding whether the lease is still held and handing the request to the connection, meets the atomicity by that.

## Subscriptions

A client delivers a [subscription](../MqlReference/subscriptions.md)'s notifications in the order they arrived, keeps its connection out of the pool while it lives, and ends it in one of three ways:

- When the application ends it, by unsubscribing, resetting or rebinding the session, closing the connection or returning its lease, the subscription ends without an error, and notifications that had not been read are dropped.
- When the server ends it with [SubscriptionEnded](../Protocol/push.md#subscriptionended), the application reads every notification that arrived before it and then the server's error.
- When the connection fails, or the server ends the session, the application reads every notification that arrived before the failure and then the failure.

A client bounds the notifications it holds unread and stops reading its connection while the bound is reached, except while a request on the connection awaits its answer: it reads on then, past its bound, since stopping would hold the answer behind the notifications, and the server's own bound on unread pushes protects it meanwhile. It never subscribes again on its own after a connection ends. The server holds a bounded amount of notifications a client has not read in turn, and ends the session of a client that leaves more ([unread pushes](../Protocol/push.md#unread-pushes)).

## Telemetry

A client that emits telemetry follows the OpenTelemetry semantic conventions for database clients, version 1.45.0, with these values:

| Name | Value |
|---|---|
| Instrumentation scope | The client's package as its registry names it, with the client's release as its version: `groupId:artifactId` for Maven (`io.mnemic:mnemic-client`), the package name for npm, PyPI and Packagist, the module path for Go, the crate name for Rust and the package id for NuGet. Each client's telemetry page names it. |
| `db.system.name` | `mnemic` |
| `db.namespace` | The database the connection is bound to, absent on a server-level connection. |
| `db.operation.name` | The statement's leading keyword as the statement writes it, in its own case: past what comes before [a statement's first word](#a-statements-first-word), the white space MQL skips and comments, the run of ASCII letters and `_` that word begins with, such as `FROM`, `insert` or `BEGIN`, and `SUBSCRIBE` for `SUBSCRIBE1`. Absent for a statement that begins with no word, as one does that begins with a digit or with any other white space, such as U+00A0 or U+3000. A batch of two or more statements is `BATCH` and the keyword every one of them begins with, such as `BATCH INSERT`, or `BATCH` alone when their keywords differ, in case too, or one has none. An empty batch is `BATCH`. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch. A batch of one statement is reported as that statement, without a batch size. |
| Span name | `{db.operation.name} {target}`, of kind `CLIENT`, where the target is `db.namespace`, or on a server-level connection the server as a URL's authority writes it, `server.address:server.port` with an IPv6 address in brackets (`LIST [::1]:5150`). It is `{target}` alone for a statement without a leading keyword. |
| `error.type` | `<Class>/<CODE>` for an error the server answered, including a cancellation it answered and a SessionTerminated or SessionEnded notice that failed the request, such as `Conflict/TX_CONFLICT_FWW` or `Cancellation/CANCELLED`. A cancelled statement that a drain stopped is named by the class and code answered, `Transient/STATEMENT_DRAINED`, though the client reports it as cancelled. Otherwise it is one of the client values below. A commit reported as [unknown](#unknown-commit-outcomes) because its answer never came is named by the connection's failure that is its cause, since the server answered nothing. |
| `db.response.status_code` | The code of an error the server answered, [`SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated) for a request a SessionTerminated notice failed, and [`SESSION_ENDED`](../MqlReference/errors.md#session_ended) for one a SessionEnded notice failed. |
| `server.address`, `server.port` | The host as the URL writes it, an IPv6 address without its brackets, and the port of the URL. |
| `db.query.text` | The statement's text, only when the application opts in. A batch's is the text all its statements have, or their texts joined by `; `. An empty batch has none. |
| `db.client.operation.duration` | A histogram of each operation's duration in seconds, a batch's as one operation, with the span's attributes but `db.query.text` and `db.operation.batch.size`. |
| `db.client.connection.*` | The pool's metrics under the conventions' names: `db.client.connection.count` by `db.client.connection.state` `idle` or `used`, `db.client.connection.limit`, `db.client.connection.pending_requests`, `db.client.connection.timeouts`, `db.client.connection.create_time`, `db.client.connection.wait_time` and `db.client.connection.use_time`, each with `db.client.connection.pool.name`, `db.system.name`, and the `db.namespace`, `server.address` and `server.port` of the pool's connections, the host as the URL writes it. A connection being opened counts in neither state until it is open. One leased, being probed for a lease or being reset on its return counts as `used`. Connections with the same attributes are one measurement, also when they lead to [several servers](server-groups.md#which-server-answered). |
| `mnemic.client.server.wait_time` | A histogram of the time in seconds a pool's call waited until a server fitted it ([choosing a server](server-groups.md#choosing-a-server)), without opening the connection, by `mnemic.client.access`, `read` for a declared read and `write` for everything else. Each attempt of a call adds its own wait. A call that found none has the `error.type` `NoServer`. |
| `mnemic.client.server.moves` | A counter of the times a pool's call went on at another server than its attempt before. |
| `mnemic.client.server.writable_changes` | A counter of the times a pool saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | A counter of a pool's calls that failed with an [unknown outcome](#unknown-commit-outcomes), each once, however many attempts it had. A lost `COMMIT` the pool [settled](server-groups.md#a-lost-commit) is none. |

The OpenTelemetry conventions name nothing like the `mnemic.client.*` metrics, which a client that follows several servers has. Each carries `db.system.name` and no server or database, since a group's servers come and go and each address would be a series of its own.

Connections whose attributes are the same are one measurement, also when they lead to several servers: the client adds them up before it reports. What reads a gauge keeps the last of several values with the same attributes and loses the others.

A statement the client refuses before sending it is an operation like any other, with a span and a duration. Its `error.type` says why the client refused it, which [retrying transactions](#retrying-transactions) tells apart the same way:

- **For what it holds, for a limit, or on a handle the application finished**, it is `Refused`. That covers a value outside its type's range, text that is not strict UTF-8, a frame longer than the limit in force, and a connection that used every request identifier, which has not ended but takes no further request. It also covers a pool the application closed, a lease it gave back, including a transaction made through such a lease ([connection pools](#connection-pools)), and a transaction that already ended.
- **Because its connection had already ended**, it reports that end, whatever ended it:
  - `Cancellation/SESSION_TERMINATED`, with [`SESSION_TERMINATED`](../MqlReference/errors.md#session_terminated) as its `db.response.status_code`, after a [SessionTerminated](../Protocol/push.md#sessionterminated) notice, which fails every later request whatever came after it, including the stream's end, a fault, a transport failure or the application's close ([session termination](../Protocol/connection.md#session-termination));
  - `Transient/SESSION_ENDED`, with [`SESSION_ENDED`](../MqlReference/errors.md#session_ended) as its `db.response.status_code`, after a [SessionEnded](../Protocol/push.md#sessionended) notice, in the same way;
  - `ProtocolFault` after the client faulted the connection;
  - `Timeout` after the client closed it because one of its bounds, or a deadline the application gave a reset, passed;
  - `ConnectionFailed` after any other end: the server's stream ending, the transport failing, a reset or a written `ROLLBACK` the server answered with an error, the rows held after a cancel passing their bound, or the application closing the connection.

A statement, a batch or a transaction function run on a pool is an operation also when the pool leases it no connection, with the pool's failure: `Refused` for a pool the application closed and `PoolExhausted` for one that leased none within its wait. A transaction function's operation is then its `BEGIN TRANSACTION`, which it never sent.

The `error.type` of a failure the server did not answer is one of these values, whatever the client's language:

| Value | The failure |
|---|---|
| `Cancelled` | The application cancelled the request and the client settled it without a server error: it withdrew the request before writing it, or the terminal frame marked a cancelled query's rows a prefix. |
| `Timeout` | A bound of the client's passed: opening the connection, its TLS handshake, the Connect answer, a request's or a batch's timeout the application set, a cancelled request's grace, a probe or a reset. Or one had passed and the client had closed the connection before the statement. |
| `ConnectionFailed` | The connection could not be opened, its TLS handshake failed, or it ended before the answer, which leaves the outcome unknown, as when the rows held after a cancel passed their bound and the client closed it. Or it had already ended before the statement, by no fault, notice or bound. |
| `ProtocolFault` | The client faulted the connection on a frame the protocol forbids ([malformed frames](../Protocol/framing.md#malformed-frames)), before the answer or before the statement. |
| `PoolExhausted` | The pool leased no connection within its wait. |
| `NoServer` | None of the servers of a group, or of the addresses given, fits the call within its wait ([errors](server-groups.md#errors)). |
| `Refused` | The client refused the statement or a value before sending it, for what it holds, for a limit or on a handle the application finished, such as text that is not strict UTF-8 or a value outside its type's range. |
| `_OTHER` | Any other failure, as the OpenTelemetry conventions name it. |

The .NET client emits them through `System.Diagnostics` ([.NET telemetry](DotNet/telemetry.md)).

## Decoding rows into models

A client's model decoder, any it offers for an application's own types and the one the models its generator writes decode through, matches a row's columns to a model's fields by name and refuses a row of another shape, the same way in every language. A polymorphic collection's row has its subtype's own fields as columns after its own, and an `OBJECT` value decodes the same way, its fields its columns. A bridge to a serialization framework of the language's own, whose types decide their shape by that framework's rules, is no model decoder, and its guide says how it reads a row's names.

- **A column finds its field by name.** It takes the field of exactly its name, or else the field of its name as MQL compares names ([names](../Protocol/result-schema.md#names)): by Unicode 16.0's simple uppercase mappings, U+0131 and U+017F always left as they are, from the table the client carries and never through its platform's case functions, so a column `sku` fills the field `Sku`. A polymorphic value's discriminator is the column of exactly its name, or else the first of its name by that comparison, and names its subtype by the same comparison.
- **A model names each column once.** A model whose two fields are one name by that comparison, exactly or not, including a subtype's own field and a field every subtype has, or whose two subtypes are, is refused before it decodes anything: when its decoder is made, or when it compiles in a language that checks it then. A result never holds two such columns, since the names of each of its levels are unique by that comparison, so a column finds at most one field.
- **A field takes one column.** A column whose field an earlier column of the row took, by its exact name or by that comparison, is refused. That holds also when it is the column of the field's exact name and the earlier one took the field by the comparison: a decoder never chooses which of two columns of one name a field holds, and no server sends such a row.

A decoder refuses a row at the first of these it finds, in this order, and names where it differs:

1. A polymorphic value's discriminator that is missing, is not a `STRING`, or names no subtype the model has.
2. A column, in the row's order, whose field an earlier column took or that no field takes.
3. A field, in the model's order, that no column fills.
4. A value, field by field in the model's order: NULL in a field that is not nullable, a value of another type or an enum value no member names, and inside an `OBJECT` or an array's element these same refusals in this same order.

So a decoder reads a level's names before any of its values, and never reports a value of another type for a row whose columns are not the model's.

A row read without a model, by a column's name, finds the column of exactly that name, as a row that is its language's map or object looks a key up. Only a model's decoder matches names as MQL compares them.

## Code generation

An application reads rows into types of its own through its client's [model decoder](#decoding-rows-into-models). A client may also offer a generator that writes the same types, as typed models, from a database's catalog. A client that generates typed models reads the catalog only through MQL, from the [system collections](../MqlReference/system-collections.md), and reads it again when the schema level changes while it reads. Its command takes the same options and answers with the same exit codes in every language:

| Option | Meaning |
|---|---|
| `--url` | The server's URL, or the `MNEMIC_URL` environment variable when the option is absent. |
| `--out` | The file to write, or, for a language whose code keeps each class in a file of its own, the folder of those files. A `{database}` in it is replaced by the database's name, also when the database comes from the URL. |
| `--database` | A database to generate, instead of the URL's. It is repeated for several, each needing `{database}` in `--out`. |
| `--namespace`, `--collection` | Generate only the namespaces or collections named, repeated for several. |
| `--fingerprint` | The server certificate's [fingerprint](#certificate-fingerprints), or the `MNEMIC_TLS_FINGERPRINT` environment variable when the option is absent. |
| `--ca-file` | Certificate authorities to trust besides the platform's roots. A runtime that cannot add to its platform's roots trusts its own bundled roots and the file instead, or validates the server against the platform's roots and, only when they refuse its certificate, against the file's alone, and its guide says so. |
| `--check` | Write nothing, and fail when the file differs from what would be written, or, for a folder, when a file is missing from it or differs, or one the command wrote there is not generated any more. |
| `--help`, `-h` | Print the options the command takes and exit with `0`, without connecting or writing anything. An option given beside it that the command refuses wins over it: an unknown option, one given without its value, or one whose value is malformed makes the command exit with `2` as it would without `--help`. The options it requires and the environment are not checked, so `--help` alone prints the help. |

The command exits with:

- `0` when it wrote the file or the folder or found it current, or printed its help;
- `1` when `--check` found it stale or missing, when the server could not be reached, including by a failed TLS handshake, or refused or failed a request, and when a `--namespace` or `--collection` names nothing the catalog holds;
- `2`, before it connects, when an option is missing, unknown or malformed:

- a URL, from `--url` or `MNEMIC_URL`, that is empty or does not parse, or one that names no database, its database empty or [white space](../Protocol/framing.md#white-space) alone, without `--database`;
- a `--database` or `--namespace` that is empty or white space alone;
- a `--collection` not written `[Namespace].[Name]`, each part bracketed by the [bracket rule](../MqlReference/syntax.md#characters-in-a-bracketed-name), since every collection is named so;
- a fingerprint, from `--fingerprint` or `MNEMIC_TLS_FINGERPRINT`, that is empty or not written by the [fingerprint grammar](#certificate-fingerprints), or that names other bytes than the URL's `fingerprint`;
- a `--ca-file` that cannot be read or holds no certificate;
- a fingerprint, from `--fingerprint` or `MNEMIC_TLS_FINGERPRINT`, or a `--ca-file`, with a `tcp://` URL, which presents no certificate;
- a fingerprint, from the URL, `--fingerprint` or `MNEMIC_TLS_FINGERPRINT`, together with a `--ca-file`, since a fingerprint replaces the authorities a CA file adds.

An option given on the command line is used as given, so an empty or malformed value (`--url ""`, `--fingerprint ""`) exits with `2` and never falls back to its environment variable or to no value. An environment variable is read only when its option is absent, and its value is used as given too: a `MNEMIC_URL` or `MNEMIC_TLS_FINGERPRINT` that is set but empty or malformed exits with `2` as well, and only an unset variable means the option has no value.

The file, or every file of the folder, is the same for the same catalog, since its entries are in a fixed order and it holds no time. Its first line names the generator and the catalog it came from, as `Generated by <generator> from Mnemic <release>: database '<database>', schema level <level>.`, inside the comment or marker its language uses for generated files. In a language whose files must begin with something else, the first comment line after it does. What it holds follows the rows a server sends ([rows](../Protocol/rows.md)):

- A model's fields keep the catalog's names and order, including `Meta`, and a polymorphic collection's model has its discriminator first and `Envelope`, which is never NULL.
- A field is nullable when the catalog declares it nullable, including the own fields of a collection's subtype and the fields of a polymorphic field's subtypes.
- An enum is generated with the values a row carries, not its labels.
- A collection's descriptor gives its name and each field's name bracketed by the [bracket rule](../MqlReference/syntax.md#characters-in-a-bracketed-name), each `]` of a name doubled, and its primary key and discriminator by their plain names, which index the fields. Every name the catalog holds can be written so.
- A generated model decodes through the client's [model decoder](#decoding-rows-into-models), which refuses a row of another shape: a missing or extra column, a value of another type, NULL in a field that is not nullable, or an enum value no member names. It finds each column by its name, so the columns' order is not checked.
