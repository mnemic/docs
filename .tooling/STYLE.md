# House style

These are the rules every page of the Mnemic manual follows, the shape of each kind of page, and the lint that checks them.

The site publishes nothing under `.tooling/`, so this page is for the people and agents who write the manual. The Mnemic repository's root `AGENTS.md` holds the rules for every change, and this page holds the ones for prose. The lint names a rule by its number here, such as `(rule 5)`.

## Rules

### 1. Everyday case first

Order every section the same way: a purpose sentence, the smallest complete example, what it prints, the options, then `### Details` for the exact rules.

Example: "`RunTx` runs your function in a transaction and runs it again if another transaction wrote first.", followed by the program.

### 2. Open with what the reader can do

Open every page with one complete sentence of 25 words or fewer that says what the reader can do. It becomes the search snippet. Never open with an "In this section" blockquote. `release-notes/` and `Protocol/` are exempt.

Example: "Read rows as values of your own types by describing a collection's columns once."

### 3. Example before rule

Put an example next to every rule a reader must follow.

Example: the `ON CONFLICT` program, then "`EXCLUDED.[Field]` reads the value the INSERT proposed."

### 4. Speak to the reader

Guides and how-tos speak to the reader in the imperative. The specifications, `Clients/conventions.md` and `Protocol/`, keep "A client …".

Example: "Install the client for your language:" rather than "An application installs the client of its language …".

### 5. One idea per sentence

Aim for 25 words. A sentence has at most 40 words in a guide and 60 in the reference and the specifications, in prose and in a table cell. Split at the second "which" or "whose".

Example: "The call rejects with a `MnemicError`. Branch on its `code`."

### 6. One topic per paragraph

A paragraph has at most 120 words in a guide and 200 in the reference and the specifications. Give a second topic a subheading.

Example: a 484-word paragraph on the server's memory becomes the subsections "Memory", "Limits and background work" and "Vector-index cache".

### 7. Lists, steps and tables

Use bullets for parallel facts, numbered lists for steps and ordered checks, and tables for options or for three or more outcomes. Never chain clauses with semicolons.

Example: the retry rule as a "Deciding failure | What RunTx does" table.

### 8. Goal or condition first

Example: "To start over, connect without a database and run `DROP DATABASE [shop]`."

### 9. Name who acts and what results

Example: "The client refuses the statement before sending it", set against "the server returns `UNIQUE_VIOLATION`".

### 10. Plain wording

Write "including X" before the noun, and "its own" only for contrast. Never write "X included" after a noun, "alike", "naturally", "transparently", "simply", "just", "exactly what … need" or "a clear error".

Example: "every white-space character, including U+00A0".

### 11. Every refusal names its code

Name the code and link it.

Example: ``fails with [`SCHEMA_LEVEL_MISMATCH`](../MqlReference/errors.md#schema_level_mismatch)``.

### 12. Exact numbers

Give numbers exactly, with units, and write formulas as formulas. Check each against the code.

Example: "50% of (available memory − 1 GiB), and at least 256 MiB".

### 13. Define terms, describe behaviour

Define a term where it first appears, or link it to `MqlReference/concepts.md`. User pages describe behaviour a reader can observe, never engine types, syntax trees, frames or allocations. .NET API names appear only on .NET pages. `Protocol/` and `release-notes/` are exempt from the ban on internals.

Example: `` `Meta`, the row's revision and timestamps ([Meta fields](system-collections.md#meta-fields)) ``.

### 14. One owner per rule

State a rule in full once. Elsewhere, give one sentence and a link.

Example: `What your reads see is in [What a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets).`

### 15. One sample database

Examples run on `shop`, which `MqlReference/sample-database.md` defines and each client README creates. No guide page except the README runs a migration on it, with one exception, which the harness runs after the guide's other pages: the closing section of Code generation. A program that shows a migration of its own, such as the .NET guide's classes that create their collections, runs it on a database it creates and drops itself. An MQL reference page adds what it needs in at most one setup block.

Example: "These examples run on the sample database your README created."

### 16. Complete programs that read MNEMIC_URL

Every block is a complete program, in every language, .NET too. It reads its connection from `MNEMIC_URL` alone. That URL carries `?fingerprint=` with the server certificate's fingerprint when the client has no other reason to trust the certificate, as for the quickstart's self-signed one. The fence names the file, and the run command follows. Project files (`go.mod`, `package.json`, `Cargo.toml`, `composer.json`, `settings.gradle.kts`, `build.gradle.kts`) are titled blocks.

Example: ` ```go title="main.go" ` with `mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))`, then `go run .`, against `MNEMIC_URL=tcps://sa:<password>@localhost:5150/shop?fingerprint=<fingerprint>`.

### 17. Show what an example produces

After a program, write "It prints:" and a ` ```text ` block. After a read in the MQL reference, write "Returns:" and a table. The tests compare both by the grammar in [What an output matches](#what-an-output-matches): `<uuid>`, `<instant>`, `<n>`, `<hex>` and `<fingerprint>` stand for values that vary inside a line, and a line that is exactly `...` stands for any number of lines.

Example: "It prints:" followed by `ELE-2001: Aurora headphones, 540.00`.

### 18. Examples run twice and fail loudly

Generate ids or use `ON CONFLICT`, and print stable fields, not generated ids. A program on a guide page that changes the sample database puts back what it changed before it ends, so every example finds the database the README made, whichever examples ran before it. Only the section rule 15 excepts leaves it changed. A watcher stops after a stated number of notifications or a bounded wait, and exits non-zero if it times out.

Example: `for change in changes.take(1, timeout=10):`.

### 19. Code fits its column

A code line in `Clients/`, `Clustering/` or a root guide has at most 100 characters, and a tab counts to the next multiple of four. Write MQL inside client code as a multi-line string with one clause per line, and a shell command with one flag per line. Generator output that a harness compares byte for byte keeps the generator's lines: mark its fence `generated`, and the rule passes it. The lint holds this rule as a ratchet, so a page's long lines can only become fewer.

Example: a Go raw string with `FROM …`, `WHERE …` and `ORDER BY …` on separate lines.

### 20. Tag statements sql

Tag an MQL statement `sql`, never `mql`. Leave a syntax outline untagged, and write it in the notation of `MqlReference/syntax.md#reading-the-syntax`: `[ ]` is optional, `{ a | b }` is a choice, `<collection>` is a placeholder that includes its brackets, `...` repeats and parentheses are literal. A statement meant to show an error starts with `-- fails with <CODE>`. A statement that reads `@name` parameters starts with a comment that gives their values, such as `-- @maxPrice = 1500, @tag = 'wireless'`: a quoted string, a number, `TRUE`, `FALSE` or `NULL` for each, which the MQL reference test binds.

Example: `FROM <collection> [AS OF <instant>] [WHERE <condition>]`.

### 21. Notices are GitHub alerts, used sparingly

Use the five alert kinds: `[!IMPORTANT]` marks a rule the reader must not miss, `[!WARNING]` a risk of data loss or a security risk, and `[!CAUTION]` an irreversible step. `[!NOTE]` and `[!TIP]` are rare. Write the marker alone on its line and the body on the next. Never put two notices in a row, and never put a step the reader needs to succeed inside one. A bold label in a blockquote is no notice.

Example:

```text
> [!CAUTION]
> `DROP DATABASE` deletes its files and cannot be undone.
```

### 22. Headings

Headings use sentence case. Guide tasks start with a verb ("Back up a database"), and reference sections are named by statement (`## CREATE INDEX`). A heading that another page links to keeps its text or leaves an `<a id>` behind.

Example: `<a id="tls-connection-fails"></a>` above a retitled troubleshooting entry.

### 23. How pages end

Reference pages end with `## Common mistakes`, then `## See also`, which holds only list items that open with a link. Tutorials and overviews end with `## Next steps`: links, each with a short reason. Nothing follows See also.

Example: `- [Transactions](transactions.md) — run several writes as one.`

### 24. Quote the literal message

Quote the message a user sees, so a search for it finds the page.

Example: "Go reports `x509: certificate signed by unknown authority`."

### 25. Say which host provides a feature

When a host cannot provide a feature, open its section with an `[!IMPORTANT]` that names the host that can. A refusal that applies on every host is a limitation, stated on `limitations.md`, and takes no `[!IMPORTANT]`: the engine refuses WAL archiving beside storage encryption on every host, for example.

Example:

```text
> [!IMPORTANT]
> <The feature> needs <the host that can>. <What the other host offers, with a link.>
```

What needs Mnemic Enterprise is no matter of the host, and carries the marker of [rule 28](#28-say-what-needs-mnemic-enterprise) instead.

### 26. The standing rules

- Never hard-wrap prose: a paragraph, list item or blockquote is one line.
- Describe only what is shipped.
- No history wording ("no longer", "used to", "previously", "new in"), phases or PR numbers.
- Every client example runs in its guide test.
- Anchors other pages link to keep working, or every link to them is updated.

Example: "two concurrent `CREATE USER [bob]` statements create one user", not "… no longer produce two rows".

### 27. The server's certificate has a fingerprint

Name the server's certificate by its fingerprint: the SHA-256 of its SubjectPublicKeyInfo, which stays the same when the server renews the certificate. Never call it a pin, in prose, tables, headings or code, including identifiers and option names. MQL's `PIN`, `PINNED` and pinned references keep their names.

Example: "Copy the certificate fingerprint from the server's log", never "copy the pin".

### 28. Say what needs Mnemic Enterprise

The manual covers Mnemic and its add-on, Mnemic Enterprise. Mark each page, section, table row and list item that needs the add-on. What is not marked is in every edition, and there is no marker for that.

**A page or a section** carries the marker as a paragraph of its own, directly under its heading, with a blank line between and nothing else in it:

```text
Available in: **Mnemic Enterprise**, license capability `cluster`.
```

- Name several capabilities as "license capabilities `cluster` and `follower-reads`." Those two are the only ones. Where none is needed, as for the page on licensing, end after the name: `Available in: **Mnemic Enterprise**.`
- Under the title it holds for the page. Under a deeper heading it holds up to the next heading of the same or a higher level.
- A section never repeats the marker of the page or the section around it. It carries its own only where it needs another capability.
- The opening sentence of rule 2 follows the marker and stays the search snippet.
- An `<a id>` that keeps an old anchor alive stands above the heading, never between the heading and its marker.
- Every page of `Clustering/` and `licensing.md` carry the marker under their title.

**A table row or a list item** on a page that holds both kinds carries a badge: `**Enterprise**` at the end of the row's first cell, or `**Enterprise.**` after the link an item opens with. An item or a row that opens with a link to a marked page always carries it. Under a marker nothing does, since the marker says it already.

```text
| [Clusters](Clustering/README.md) **Enterprise** | `cluster` |

- [Clusters](Clustering/README.md) — **Enterprise.** Several servers hold the same data.
```

The site shows the marker and the badge as one badge, and leaves out or folds what carries them when a reader chooses the edition "Free". A form it cannot read stops its build.

**Words.** The product is "Mnemic" and the add-on "Mnemic Enterprise". A server without the add-on is complete, and Enterprise adds to it. Never write "free server", "community edition", "open source" of the server, or "paid version". Give no price and no date, praise neither edition, and name no release that does not exist. In running text, name the add-on in words: "With Mnemic Enterprise, several servers hold the same data", with a link to `Clustering/README.md`.

**A client** works with several servers in every edition, and the servers need Enterprise. So a page or a section on several servers carries the marker, and its second paragraph says that only the servers need the add-on.

## Code blocks

A fence's info string starts with the language, and the harnesses and the walkthrough read only these words:

| Info string | Meaning |
|---|---|
| `sql` | An MQL statement. The MQL reference test parses and runs it. |
| None | A syntax outline in the notation of rule 20. |
| `text` | Output. After "It prints:", the harness compares it with what the block before printed. |
| `bash`, `powershell` | A shell command. The [walkthrough](walkthrough/README.md) runs `bash`, `sh` and `shell` blocks in bash, and `powershell`, `pwsh`, `ps1` and `ps` blocks in PowerShell. |
| `csharp`, `ts`, `python`, `go`, `java`, `kotlin`, `rust`, `php` | A program in a client guide, run by that client's guide test. |
| `title="<file>"` | Writes the block into that file instead of running it, as for a project file or `compose.yaml`. |
| `generated` | Generator output that a harness compares byte for byte. Rule 19 passes it. |
| `no-run` | A shell block the walkthrough shows but does not run: an interactive session, a step on another host, or a value the reader fills in. |

### What an output matches

Every harness that compares an `It prints:` block reads it by this one grammar: the .NET, TypeScript, Python, Go, Java, Rust and PHP guide tests, the Mnemic repository's `ShellPageExampleTests`, which runs the examples of [the shell](../shell.md), and the [walkthrough](walkthrough/README.md).

- The page and what the program printed are cut into lines at each line feed, and a carriage return before a line feed is dropped. A carriage return inside a line stays part of it.
- Spaces and tabs at the end of a line are dropped, and so are empty lines at the end.
- No output ends a line with other white space or a control character, such as a form feed or a no-break space. Each harness's language trims a different set of them, and the walkthrough, which drops only spaces and tabs, refuses such a line.
- A line that is exactly `...` stands for any number of printed lines, including none. An indented `...` is text like any other.
- Every other line matches one printed line in full and case for case, except that each placeholder stands for one value inside the line.
- A digit in a placeholder is an ASCII digit, `0` to `9`.

| Placeholder | Stands for |
|---|---|
| `<uuid>` | Groups of 8, 4, 4, 4 and 12 hexadecimal digits joined by `-`, in either case. |
| `<instant>` | A date `YYYY-MM-DD`, then `T` or a space, then `hh:mm`. Then optionally `:ss`, with an optional fraction of digits after `.` or `,`. Then any number of zone parts, each after an optional space: `Z`, `UTC`, or an offset of `+` or `-` and `hh`, `hhmm` or `hh:mm`. Then optionally a zone id in square brackets. |
| `<n>` | An optional `-`, digits, and optionally `.` and more digits. |
| `<hex>` | One or more hexadecimal digits, in either case. |
| `<fingerprint>` | A certificate fingerprint: 64 hexadecimal digits, in either case. |

So `<instant>` matches the forms the clients' standard formats print, such as `2026-11-26T17:25:41.412Z`, `2026-11-26 17:25:41.412000+00:00`, `2026-11-26 17:25:41 UTC`, `2026-11-26 17:25:41.412 +0000 UTC` and `2026-11-26T17:25:41.412+01:00[Europe/Stockholm]`. It matches no zone by another name, such as `CET`, so print such an instant in UTC or with its offset.

Written as regular expressions, the placeholders read the same in every harness's engine. A digit is `[0-9]`, because `\d` also matches other scripts' digits in some engines, including .NET's:

```text
<uuid>     [0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}
<instant>  [0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:[.,][0-9]+)?)?(?: ?(?:Z|UTC|[+-][0-9]{2}(?::?[0-9]{2})?))*(?:\[[^\]]+\])?
<n>        -?[0-9]+(?:\.[0-9]+)?
<hex>      [0-9A-Fa-f]+
<fingerprint>  [0-9A-Fa-f]{64}
```

[`walkthrough/fixtures/pages/placeholders.md`](walkthrough/fixtures/pages/placeholders.md) prints every form above and each line the grammar refuses, and the walker's fixture test walks it, beside a page the test writes with a carriage return inside a line.

A `Returns:` table is compared cell by cell by the MQL reference test, with white space outside quotes ignored. In a cell, `<instant>`, `<uuid>`, `<n>`, `<hex>` and `<fingerprint>` stand for an instant, a GUID, a number, hexadecimal digits or a fingerprint as MQL writes it, quoted or not, and a row of `...` stands for any number of rows. Inside a quoted value, a control character other than a tab shows by its code point, such as `<U+0000>` for a NUL. A path the statement names reads as the statement names it, such as `'/backups/shop.mnemic'`, although the test keeps the file in a folder of the page's own.

### What the guide harnesses prove

Each client's guide test runs its guide by one rule: the Mnemic repository's `DotNetGuideTests` and the TypeScript, Python, Go, Java, Rust and PHP guide tests of the clients repository. Each proves every point below on fixture guides of its own, one that uses every mechanism and one for each fault. The .NET test proves the faults a page shows before anything runs, such as a page the list does not link, on pages its `GuideProgramTests` write:

- The guide is the README and the pages its `## Pages` list links, in that order. A page the list does not link fails, and so does a listed page the folder lacks.
- The README runs first, on a database no example has touched. Once it ran, the database's catalog is the one `MqlReference/sample-database.md`'s script makes in a database of its own.
- Every later page runs in the list's order on that database, and Code generation's closing section runs last, the one place after the README that migrates it (rule 15). A program that migrates in another section fails. The .NET guide has no Code generation page, so a migration after its README fails as a change does.
- After every program of a page after the README, the database is what the README made (rule 18): each collection as `DESCRIBE COLLECTION` describes it, without its identity and counts, its rows without their `Meta`, and the enums. A temporal collection's rows are its versions valid now or later, each with its `ValidFrom` and `ValidTo`, so a program that cuts or extends a current version's validity fails as one that changes a row does. A program that begins a migration sets what the programs after it must leave.
- A `text` block after a paragraph that ends "It prints:" is compared with what the program before it printed, by [the grammar above](#what-an-output-matches).
- A program reads its connection from `MNEMIC_URL`, and one that connects with a URL written into it fails.

Since every program leaves the database as the README made it, each prints what its page shows whichever pages ran before it, and when it runs again. Some harnesses also run the pages again, in another order or on a database only the README made. Those runs catch what the comparison leaves out: a page that reads a file or a variable another page wrote, or prints a document's revision, prints otherwise there, and its fixture fails.

## Page anatomies

### Tutorial

`quickstart.md` and `MqlReference/tour.md`.

- The H1 names the outcome ("Quickstart", "A tour of MQL").
- The opening sentence says what you will have at the end, and roughly how long it takes.
- `## Before you start`: 2-4 bullets (Docker, a runtime, a server).
- Numbered `##` steps, one action each: a sentence, then the block, then "It prints:" or "Returns:" with the output. A program carries a file title, and a shell command has one flag per line.
- Every step's output is checked: the quickstart by mnemic's `QuickstartPageTests` (`Engine/Tests/Mnemic.Server.Tests`) and the walkthrough, the tour by the MQL reference test.
- `## If something goes wrong`: a link to `troubleshooting.md#first-program-problems`.
- `## Next steps`: 3-5 links, each with a short reason.
- No exact rules: link to them instead.

### How-to

`installation.md`, `backup-restore.md`, `studio.md`, `shell.md` and a client's `connecting.md`.

- The H1 names the task area.
- The opening sentence says when you need it.
- `## Before you start`: permissions, volumes, versions, and which role runs the statements.
- One `##` per task, starting with a verb ("Back up a database"). Inside it, numbered steps whose commands run as written on the shipped image. Run statements in the shell (`shell.md`) or in Studio (`studio.md`). A closing "Check it worked" step shows what success looks like.
- An `[!IMPORTANT]` at the top of a task a host cannot do (rule 25).
- Notices only for irreversible or security steps.
- A line that links the matching `troubleshooting.md` entries.
- `## See also` last, links only.

### Client guide README

`Clients/<Lang>/README.md`.

- The H1 is "<Lang> client". One sentence on what it is, its package and its runtime.
- `## Before you start`: the runtime version, a server (the quickstart's, or yours) and `MNEMIC_URL`. The TypeScript guide says that Node.js 24 runs the examples as written and that the client supports 22.12 and later. In the PHP guide this section holds the requirements and keeps `<a id="requirements">`.
- `## Install` (anchor kept): the install command alone as the first block, then the commands that create a project without prompting, then the run command. The project commands:
  - .NET: `dotnet new console`
  - TypeScript: `npm init -y` and `npm pkg set type=module`
  - Python: `python -m venv .venv`, the environment's activation (`source .venv/bin/activate`, or `.venv\Scripts\Activate.ps1` in PowerShell) and `pip install mnemic`, as bash and PowerShell blocks
  - Go: `go mod init example.com/shop`
  - Java: titled `settings.gradle.kts` and `build.gradle.kts` blocks
  - Rust: `cargo new shop --vcs none`
  - PHP: `composer init --no-interaction --name example/shop`
- `## The examples' collections` (anchor kept, above the first program): the sample database script from `MqlReference/sample-database.md`, verbatim inside the language's strings. Then one sentence on `BEGIN MIGRATION 0` that links `migrations.md`, and how to start over: a server-level connection and `DROP DATABASE [shop]`.
- `## A first program` (anchor kept): the program as the first block, reading `MNEMIC_URL`, with a file title, then the run command and "It prints:".
- `## Next steps`: your own types, a transaction and a subscription, each with a reason, and the shell and Studio for statements run by hand.
- `## What the client is made of`: links `protocol-core.md` where the client has one, keeping `<a id="the-protocol-core">` on that bullet.
- `## Errors` (anchor kept): two sentences and a link to `errors.md`.
- `## Pages`, in the canonical order: Connecting, Queries, Your own types, Values, Transactions, Errors, Subscriptions, Temporal collections, The pool, Cancellation, Telemetry and Code generation. The client's own extras follow (.NET "Reading and writing", Java "Kotlin"), and The protocol core comes last.

### Client guide topic page

`Clients/<Lang>/<topic>.md`.

- The H1 is the shared topic title, the same in all seven guides.
- An opening sentence of 25 words or fewer, written to "you".
- One line: `These examples run on the sample database your [README](README.md#the-examples-collections) created.`
- The lead `##` is the everyday task: 1-3 sentences, a complete program and "It prints:".
- Further `##` tasks, ordered by how often they are needed, each shaped the same way.
- `### Details` under a task: the exact rules as bullets or a table. A rule every client shares gets one sentence and a link to `Clients/conventions.md`, and server behaviour links its MQL owner, such as `transactions.md#what-a-server-transaction-gets`.
- No migration on `shop`, except the closing section of `codegen.md`, which the harness runs after the other pages. A program that migrates runs on a database it creates and drops.
- `## See also` last: the MQL topic, the conventions section and sibling pages, links only.
- A section heading that other pages link to is the same in every language.

### MQL statement reference page

`MqlReference/<topic>.md`.

- The H1 is the topic in plain words.
- One plain opening sentence, which becomes the site description.
- An intro of 1-3 sentences that gives the everyday case.
- An optional setup block, introduced by "This page's examples also need:", which adds what the page needs on top of the sample database.
- For each statement, `## STATEMENT`:
  - a one-sentence purpose;
  - an untagged syntax outline in the notation of rule 20;
  - 2-5 `sql` examples, the first the everyday case on the sample database, and a read followed by "Returns:" and a small table;
  - `### Clauses`: a clause, meaning and default table when there are more than two clauses;
  - `### Rules`: bullets, the most-hit first;
  - `### Errors`: each code, when it happens and how to fix it, linked to `errors.md#<code>`;
  - `### Details`: limits, temporal and subtype interplay, concurrency, and plan notes as observable behaviour.
- `## Common mistakes`: each mistake keeps its `<a id="pitfall-…">`.
- No `## Detailed syntax and execution` or `## Usage pitfalls` section: a detail goes in its statement's `### Details`, and a mistake in `## Common mistakes`.
- An "Each client's way" line that links the seven client pages, where the clients have a counterpart. The pages on queries, transactions, subscriptions, cancellation and temporal collections always have one.
- `## See also` last, links only.
- A split page keeps a one-line `##` stub for each section that moved away.

### Concept page

`MqlReference/concepts.md`, `sample-database.md`, `temporal.md`, `polymorphism.md` ("Subtypes"), `composite-types.md`, `views.md`, `materialized-views.md` and `triggers.md`.

- The H1 is the concept.
- The opening sentence says what it lets you model.
- `## What it is`: 2-4 sentences and one minimal example on the sample database.
- Task sections in the order a user meets them (create, query, change), each with an outline or a link, an example and "Returns:".
- `## Rules`: bullets.
- `## Details`: limits and observable internals.
- An "Each client's way" line that links the seven client pages.
- `## Common mistakes`, then `## See also`.
- `concepts.md` ends in a glossary: abort-only, session state, lease, spill, discriminator, schema level, revision, `Meta` and the `Body` shorthand.
- `sample-database.md` holds a table of each collection, its kind and the pages that use it; the one setup script; its fixed data; and how to start over.

### Operator page

`configuration.md`, `operations.md`, `security.md`, `upgrade.md` and `wal-archiving-pitr.md`, and the pages of `Clustering/`, whose statements no harness runs, since they need Mnemic Enterprise.

- The H1 is the area.
- The opening sentence says what you configure or run.
- `## At a glance`: a table of defaults or a checklist.
- Task sections shaped as how-to steps for the container image `ghcr.io/mnemic/mnemic:1`, with statements run in the shell or in Studio.
- A feature a host cannot turn on opens with an `[!IMPORTANT]` that names the host that can (rule 25).
- Every setting gives its name, default, unit, when to change it and how.
- Monitoring names the real metric, as `/metrics` shows it, and the log line to alert on.
- Commands run as written against the documented image.
- `## See also` last.

### Troubleshooting page

`troubleshooting.md`.

- Groups in this order: `## First program problems` (developers), then connection, server start, storage and recovery, backups and permissions, and support.
- Each entry is a `##` or `###` headed by the literal message or code users see. A retitled heading leaves an `<a id>` that keeps the old anchor.
- Each entry has a symptom (the exact text per client or log line), a cause (1-2 sentences), a fix (numbered steps with commands) and its code's link on `errors.md`.
- The first-program group is one table of message, cause and fix, so a search for any message lands on it.

### Error reference page

`MqlReference/errors.md` (H1 "Errors"):

- `## Reading an error`: class, code, message and position.
- `## Should I retry?`: a table from class to action: retry the transaction, fix the statement, check health or report a bug.
- One `##` per user-visible class: User, Conflict, Transient, ResourcePressure, Cancellation and Validation.
- One `###` per code, anchored by the lower-case code, such as `#tx_conflict_fww`. Each holds the engine's sample message, when it happens, how to fix it in 1-2 sentences, whether it is retryable and its SQLSTATE analogue.
- `## Engine faults`: one table of the StructuralCorruption, ContractViolation, Internal and PluginFault codes (code, class, what to do, link), with `FROM [Mnemic].[ErrorCatalog]` for the full list.
- `## Common mistakes`: the parser messages SQL users meet, such as "Expected FROM but found SELECT".
- `## See also` last.
- Mnemic's `ErrorCatalogDocumentationTests` holds the page to `[Mnemic].[ErrorCatalog]`: a ``### `CODE` `` entry under its class's `##` for each code of the six classes, a row of the engine-fault table (header `Code | Class | …`) for each fault, whose first cell is ``<a id="<code>"></a>`CODE` ``, and every link of the manual into the page landing on an anchor of it.

`Clients/<Lang>/errors.md` (H1 "Errors"):

- How a refused statement surfaces in the language, as a runnable example.
- A second example for a refused connection.
- A table of the client's own error types.
- Each code links its MQL anchor.
- What to retry, linked to `transactions.md`.

## The style lint

[`scripts/Test-DocsStyle.ps1`](scripts/Test-DocsStyle.ps1) checks every page whose path has no part that starts with a dot, which is every page the site publishes. It runs in Windows PowerShell 5.1 and in PowerShell 7 on any platform, and prints each failure as `path:line: rule: message`:

```powershell
pwsh .tooling/scripts/Test-DocsStyle.ps1                       # check every page
pwsh .tooling/scripts/Test-DocsStyle.ps1 -Path 'Clients/Go/*'  # report on these pages only
pwsh .tooling/scripts/Test-DocsStyle.ps1 -IncludeBaselined     # list the baselined violations too
pwsh .tooling/scripts/Test-DocsStyle.ps1 -ListRules
```

| Rule | Kind | What it holds |
|---|---|---|
| `see-also-last` | Structural | `## See also` is the last section of a page (rule 23). |
| `see-also-links` | Structural | See also holds only list items that open with a link (rule 23). |
| `retired-section` | Structural | No "Detailed syntax and execution" or "Usage pitfalls" section and no "In this section" summary (rule 2 and the [MQL statement reference page](#mql-statement-reference-page) anatomy). |
| `mql-fence` | Structural | An MQL statement is tagged `sql`, never `mql` (rule 20). |
| `alert-kind` | Structural | A notice is a GitHub alert of one of the five kinds, its marker alone and in capitals on its line, with a body; a bold label in a blockquote is reported as a notice (rule 21). |
| `alert-adjacent` | Structural | Two alerts never stand in a row (rule 21). |
| `client-links` | Structural | `MqlReference/queries.md`, `transactions.md`, `subscriptions.md`, `cancellation.md` and `temporal.md` each link every client's page on the topic, `Clients/<Lang>/<topic>.md` (the [MQL statement reference page](#mql-statement-reference-page) anatomy). |
| `tls-pin` | Structural | No sentence, table row, heading or code line calls the certificate's fingerprint a pin: no identifier such as `certificate pin`, `--pin` or `MNEMIC_TLS_PIN` anywhere, and no pin word in text about TLS (rule 27). |
| `see-also-missing` | Structural | A client topic page, every page of `Clients/<Lang>/` but its README, ends with `## See also` (rule 23 and the [client guide topic page](#client-guide-topic-page) anatomy). |
| `opening-sentence` | Structural | Below its title and the marker of rule 28, a page opens with a paragraph whose first sentence has at most 25 words. `Protocol/` and `release-notes/` are exempt (rule 2). |
| `semicolon` | Structural | No semicolon joins two clauses in prose or in a table cell. A list item may end with one (rule 7). |
| `cell-length` | Structural | A sentence in a table cell has at most 40 words in a guide and 60 in the reference and the specifications (rule 5). |
| `edition-marker` | Structural | What needs Mnemic Enterprise carries the marker or the badge in its exact form and place, with capabilities a license names, and once. Every page of `Clustering/` and `licensing.md` carry the marker under their title, and an unmarked item or row that opens with a link to a marked page carries the badge (rule 28). |
| `mql-clause-line` | Structural | In a client program on a page in `Clients/`, in `Clustering/` or at the manual's root, no code line holds two MQL clauses, such as `FROM` and `WHERE`, in a string or in a line of a multi-line string (rule 19). |
| `shell-flag-line` | Structural | In a shell block on a page in `Clients/`, in `Clustering/` or at the manual's root, no command holds two flags on one line (rule 19). |
| `sentence-length` | Ratchet | A sentence has at most 40 words in a guide and 60 in the reference and the specifications (rule 5). |
| `paragraph-length` | Ratchet | A paragraph has at most 120 words in a guide and 200 in the reference and the specifications (rule 6). |
| `code-width` | Ratchet | A code line on a page in `Clients/`, in `Clustering/` or at the manual's root has at most 100 characters (rule 19). |
| `banned-phrase` | Ratchet | No phrase rules 10, 26 and 28 ban. |

### How it reads a page

- **Page classes.** `Protocol/` and `Clients/conventions.md` are specifications, `MqlReference/` is the reference, and every other page is a guide, including the root pages and `release-notes/`.
- **Paragraphs.** A paragraph, a list item and each paragraph of a blockquote is one paragraph. Code blocks, tables, headings and HTML lines are no prose, and an alert's marker line is no part of its body.
- **Words.** A word is a run of characters without white space that holds a letter or a digit. A link counts as its text. A code span counts as the words inside it, so `` `FROM [Shop].[Products] WHERE [Price] < 10` `` is six.
- **Sentences.** A sentence ends at `.`, `!` or `?` before white space and a word that opens with a capital, a digit or a code span. A code span never ends one, and neither do "e.g.", "i.e.", "vs.", "cf.", "approx." and "incl.".
- **Phrases.** The banned phrases are matched in prose, table cells and headings, never inside code. "X included" counts where "included" ends a clause after its noun, and "is included" or "are used to" pass.
- **The edition marker.** A paragraph, a list item, a quotation or a table cell that opens with "Available in:", in any case and with or without emphasis, is held to the form of rule 28, and so is `**Enterprise**` in bold anywhere outside a code span. A marker with a fault still marks its heading, so one fault is reported once.
- **The TLS pin.** The lint reads each sentence, table row, heading and code line as a reader sees it: a code span as its content and a link as its text. An identifier or phrase that names the fingerprint a pin counts wherever it stands, such as `MNEMIC_TLS_PIN`, `--pin`, `CertificatePin` or "certificate pinning". HTML lines and link targets are not read, so an `<a id>` that keeps an old anchor alive passes (rule 22).
- **Text about TLS.** A pin word counts only in text about TLS. It is pin, pins, pinned or pinning, alone or inside an identifier such as `with_certificate_pin`, `.pin(...)` or `pin=`. Text is about TLS when its paragraph, its table row or header, its code block or a heading above it names certificates, TLS, `tcps`, fingerprints, SHA-256, SPKI or the handshake, and a heading is when its section does. So "Pin the image to a release tag" passes, and so do MQL's `PIN` and `PINNED` and a pinned reference (`PinnedReference`, `PinnedRef<T>`).
- **Code width.** The rule holds the code on the pages in `Clients/`, in `Clustering/` and at the manual's root, not in `MqlReference/`, `Protocol/` or `release-notes/`. A tab counts to the next multiple of four columns, and a fence whose info string carries `generated` is exempt.
- **Table cells.** A row is cut into cells at each `|` outside a code span that no backslash escapes, and each cell is read as one paragraph: its sentences for `cell-length` and its semicolons for `semicolon`. A cell that is one quoted MQL string, as a value of a `Returns:` table is, or one code span, as a message a program prints is, holds no prose.
- **Semicolons.** A semicolon counts when text follows it in its paragraph, list item or cell, so a list item that ends with `;` passes. A semicolon inside a code span or of an HTML entity, such as `&amp;`, is none.
- **MQL clauses.** A clause is `SELECT`, `FROM`, `WHERE`, `GROUP BY`, `HAVING`, `ORDER BY`, `LIMIT`, `OFFSET`, `SET`, `VALUES`, `RETURNING`, `ON CONFLICT` with its `DO UPDATE SET` or `DO NOTHING`, `INSERT INTO`, `UPDATE`, `DELETE FROM`, a `JOIN` or `UNION`, in capitals and outside a bracketed name, an MQL string and parentheses, so a subquery's clauses and an array edit's `WHERE` belong to the clause around them. The rule reads the strings of a code line in a `csharp`, `ts`, `python`, `go`, `java`, `kotlin`, `rust` or `php` block, or the whole line when it opens with a clause, as a line inside a multi-line string does. A `generated` fence is exempt.
- **Shell flags.** A line of a `bash`, `sh`, `shell` or `powershell` block is cut into commands at `|`, `&&`, `||`, `;`, `$(`, parentheses and backticks, with quoted text left out. A flag is a word that opens with `-` or `--` and a letter, and in PowerShell an operator such as `-eq` or `-match` is none. A comment line holds none.

### The ratchet

Every rule ratchets per page. A page's baseline, `.tooling/style-baseline/<page>.txt`, lists the violations the page held when it was baselined, one a line as `<rule> <hash> <excerpt>`. The hash is taken from the rule and the violation's text: the sentence, the paragraph, the table row, the code line, the heading or the alert. It names no line, so:

- an edit elsewhere on the page, which moves the violation, keeps it baselined;
- a violation moved to another page takes its entry along, as when a section or a page is moved or renamed;
- an edit to the violating sentence, paragraph or line itself makes the violation new. Split the sentence or the paragraph while you are there.

A violation whose key holds no text of the page's own stays with its page: a missing client link, an empty alert, a retired heading and a heading out of place around See also. On another page the same key names another violation, so a stale entry of another page never covers it.

A violation that no entry covers fails. An entry that matches nothing passes, and the lint counts it as stale. A missing baseline directory is reported once, as `baseline`, rather than as every violation.

Two switches write the baselines:

- `-Prune` drops the entries of violations that are gone and moves the entries of moved ones. It adds none, so run it whenever a change fixes violations, with `-Path` for the pages you changed.
- `-UpdateBaseline` writes each page's baseline from the page as it is, accepting new violations. A tree that passes the check gets nothing new from it: it only drops and moves entries. Run it on a tree that fails only when accepting those violations is the decision, such as baselining a newly adopted rule.

Each prints, per page, the entries it added (and how many of them moved in) and removed, then the number of new entries in all. Keep the baseline files to what the script writes, and commit them with the pages they describe. The repository's `.gitattributes` keeps their line feeds in every checkout, so a rewrite on Windows changes no byte either.

### Requiring zero

`-RequireZero <rules>` fails every violation of the rules it names, baselined or not. It takes rule names, `structural` for every structural rule, or `all`. `-RequireZeroFor <pages>` limits it to the pages it names, with `*` wildcards:

```powershell
pwsh .tooling/scripts/Test-DocsStyle.ps1 -RequireZero structural
pwsh .tooling/scripts/Test-DocsStyle.ps1 `
    -RequireZero code-width `
    -RequireZeroFor 'Clients/*/README.md', 'quickstart.md'
```

### Where it runs

Nothing runs on GitHub. The maintainer runs every check on their own machine before a change lands on `main`:

```powershell
pwsh .tooling/Invoke-Checks.ps1
```

- [`Invoke-Checks.ps1`](Invoke-Checks.ps1) runs every `Test-*.ps1` script under `.tooling/`, each in a PowerShell of its own, and fails when one fails. A new check runs by its name alone. The checks are the lint and its fixture test, the [walkthrough's fixture cases](walkthrough/README.md#test-the-walker) that need no Docker, and [`scripts/Test-ScriptEncoding.ps1`](scripts/Test-ScriptEncoding.ps1) with its fixture test, [`scripts/Test-ScriptEncodingFixtures.ps1`](scripts/Test-ScriptEncodingFixtures.ps1).
- The encoding check fails a PowerShell file that holds a non-ASCII character and opens with no byte order mark, since Windows PowerShell 5.1 reads such a file in the ANSI code page. Spell such a character by its code point, as `[char]0x20AC`, or save the file as UTF-8 with a byte order mark.
- Mnemic's `Scripts/lint-documentation.ps1` runs the lint on its `Docs/` checkout and reports each failure under `Docs/`. It refuses a PowerShell file of either repository by the same encoding rule. Mnemic's qualification runs `Invoke-Checks.ps1` on the manual it pins.

### Testing the lint

[`scripts/Test-DocsStyleFixtures.ps1`](scripts/Test-DocsStyleFixtures.ps1) runs the lint over the trees in [`style-fixtures/`](style-fixtures/README.md) and fails unless each case has its stated outcome. A change to a rule changes its fixture case in the same commit, and a new rule adds one.
