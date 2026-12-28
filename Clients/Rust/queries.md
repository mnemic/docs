# Queries

Run statements with their values as parameters and read their rows, whose `Meta` column holds each version's metadata unless a `SELECT` leaves it out.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read rows and run a statement

`query` runs a statement and streams its rows, and `execute` runs one and returns its whole answer as a `mnemic::Outcome`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let mut rows = shop
        .query(
            "FROM [Shop].[Products]
             WHERE [Stock] > 0
             ORDER BY [Price] DESC
             SELECT [Sku], [Price]",
        )
        .await?;
    while let Some(row) = rows.next().await {
        let row = row?;
        let sku: String = row.get("Sku")?;
        let price: Decimal = row.get(1)?;
        println!("{sku} {price}");
    }

    let whole = shop
        .execute(
            "FROM [Shop].[Products]
             WHERE [Sku] = 'ELE-2001'",
        )
        .await?;
    println!("{}", whole.rows()[0].names().join(", "));
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
ELE-2001 2490
CMP-1101 1490
CMP-1102 690
HOM-3001 540
Sku, Name, Price, Stock, Tags, Dimensions, Embedding, Meta
```

A query without a `SELECT` returns every field and the `Meta` column, which holds the version's revision and timestamps ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). [Your own types](types.md) reads it as a `mnemic::Meta`.

### Details

- `next` reads the next row, or `None` once the answer ended, and an error that ends the answer is the last item. A write whose rows end so [may have committed](transactions.md#unknown-commit-outcomes). `collect()` reads every row left into a `Vec`.
- A `mnemic::Row` holds the columns in their order. `get` reads one by name or position as a Rust type, `value` gives its `mnemic::Value`, `names` names the columns and `iter` walks names and values together.
- `execute` returns once the answer ended. Its `Outcome`'s `kind()` says what the statement reports, as the table below shows. `Rows::outcome()` is the same once a query's rows ran out.

| `kind()` | When | Read with |
|---|---|---|
| `OutcomeKind::Affected` | A write, with the number of documents it changed. | `affected_count()` |
| `OutcomeKind::Done` | A statement that counts none, such as `BEGIN TRANSACTION`. | `transaction_id()`, which names the transaction it began |
| `OutcomeKind::Rows` | A statement that answered with rows. | `rows()`, and `is_statement_outcome()`, which marks a write's `RETURNING` |

## Values travel as parameters

A value reaches a statement only as a parameter, so no value can change what the statement means. `mql!` writes a statement from a format string, as `format!` does, and makes each `{…}` a parameter. `Statement::new(text).bind(name, value)` binds the parameters a text names with `@`, the name given without it:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal, Statement, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let minimum = Decimal::from(1000);
    let expensive = shop
        .execute(mql!(
            "FROM [Shop].[Products]
             WHERE [Price] >= {minimum}
             ORDER BY [Sku]
             SELECT [Sku]"
        ))
        .await?;
    println!("{} cost 1000 or more", expensive.rows().len());

    let stocked = Statement::new(
        "FROM [Shop].[Products]
         WHERE [Stock] BETWEEN @low AND @high
         SELECT [Sku]",
    )
    .bind("low", &10)
    .bind("high", &20);
    let stocked = shop.execute(stocked).await?;
    println!("{} have 10 to 20 in stock", stocked.rows().len());

    let either = mql!(
        "FROM [Shop].[Products] \
         WHERE [Sku] = {} OR [Sku] = {other} \
         SELECT [Name]",
        "ELE-2001",
        other = "CMP-1102"
    );
    println!("{}", either.text());
    println!("{} named", shop.execute(either).await?.rows().len());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2 cost 1000 or more
1 have 10 to 20 in stock
FROM [Shop].[Products] WHERE [Sku] = @p1 OR [Sku] = @p2 SELECT [Name]
2 named
```

A variable `{minimum}`, a positional `{}` and a named `{other}` with `other = …` each become a parameter, written `@p1`, `@p2` and so on in the order the values appear. A `\` at the end of a line goes on with the next line's text, without the line break and the indent, so `text()` prints the statement on one line.

### Details

- A parameter's MQL type follows the Rust type of its value, never the value itself: an `i32` binds as an `INT32`, an `i64` as an `INT64` and a `Decimal` as a `DECIMAL` ([binding values](values.md#binding-values)).
- A type with no one meaning, such as a `char`, does not compile. A value the client cannot bind, such as a `VECTOR` holding a NaN, is refused with an `Error::Refused` by the call that sends the statement, before anything is written.
- `mql!` skips every `@pN` the text already uses, so a template combines with parameters of your own. `{{` and `}}` write a brace.
- `mql!` checks where its values stand when it compiles. A `{…}` inside a quoted string, a bracketed name or a comment, where no parameter can stand, does not compile. So `mql!("WHERE [Name] = '{name}'")` is an error rather than a quoted value, and `mql!("WHERE [Name] = {name}")` is the way to write it.
- It reads the format string as MQL does. A bracketed name holds every character up to the first `]` that no other `]` follows, including `'` and `[`, and `]]` inside it is one `]` of the name ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)). So `[O'Brien]` and `[a]]b]` hide no `{…}` after them, and a `{…}` inside a name does not compile.
- A `[` opens a name, the element marker `[]` or an array literal, as [square brackets](../../MqlReference/syntax.md#square-brackets-names-and-arrays) decide. An array's elements are values, so `SET ([Tags]: [{first}, {second}])` and `ALTER [Tags] (APPEND [{tag}], INSERT [{tag}] AT 0)` send each value as a parameter.
- After `:`, a `[` followed by a value's start, such as a digit, opens an array, so a field copy from `[1st]` is written `([1st])`.
- What a `[` opens can hang on what a `{…}` stands for, since a composed statement may end with an edit verb, a `:` or `DEFAULT`, or leave an array open. Where a `{…}` is among the tokens that decide it, `mql!` leaves the verdict to the whole text, which `build` reads when the statement is made.
- So with `let edit = mql!("ALTER [Tags] (APPEND");`, the statement `mql!("UPDATE [Shop].[Products] SET ({edit} [{tag}])) WHERE [Sku] = {sku}")` compiles and appends its value.
- Text a program builds with `format!` and passes as a `&str` or a `String` is sent as written.

## Building a statement

To build a statement from parts the program chooses as it runs, compose it with `mql!` from smaller statements, each keeping its values parameters. A `StatementBuilder`, from `Statement::builder()`, builds one piece by piece: `text` appends MQL as written, `name` a bracketed name and `value` a parameter, and `build` returns the `Statement`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal, Statement, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let in_stock = mql!("[Stock] > {}", 0);
    let cheap = mql!("[Price] < {}", Decimal::from(1000));
    let composed = mql!(
        "FROM [Shop].[Products] \
         WHERE {in_stock} AND {cheap} \
         SELECT [Sku]"
    );
    println!("{}", composed.text());

    let built = Statement::builder()
        .text("FROM ")
        .name(["Shop", "Products"])
        .text(" WHERE ")
        .name(["Stock"])
        .text(" > ")
        .value(&0)
        .text(" SELECT [Sku]")
        .build()?;
    println!("{}", built.text());

    let skus = shop.execute(composed).await?;
    println!("{} in stock and cheap", skus.rows().len());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
FROM [Shop].[Products] WHERE [Stock] > @p1 AND [Price] < @p2 SELECT [Sku]
FROM [Shop].[Products] WHERE [Stock] > @p1 SELECT [Sku]
2 in stock and cheap
```

`build` reads the whole text by the same rules. It refuses a value inside a quoted string, a bracketed name or a comment, and text that ends inside one, as `mql!` does. It also refuses a value touching a name, and two values side by side.

## Names

The name of a collection or a field is no value and cannot be a parameter. `mnemic::Name::new(parts)` writes one as text, each part in brackets and the parts joined by dots, which `mql!` interpolates as text. `mnemic::quote_name` brackets one part:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Error, Name, mql, quote_name};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let collection = Name::new(["Shop", "Customers"])?;
    let counted = shop
        .execute(mql!(
            "FROM {collection}
             SELECT COUNT(*) AS [Count]"
        ))
        .await?;
    println!("{} customers", counted.rows()[0].get::<i64>("Count")?);

    println!("{}", quote_name("Unit price (€)")?);
    println!("{}", quote_name("O'Brien")?);
    println!("{}", quote_name("a]b")?);
    println!("{}", Name::new(["Sales [EU]", "Orders"])?);
    if let Err(Error::Refused(refusal)) = quote_name(" ") {
        println!("refused by the rule {}", refusal.rule().unwrap_or_default());
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
3 customers
[Unit price (€)]
[O'Brien]
[a]]b]
[Sales [EU]]].[Orders]
refused by the rule white-space
```

Its message reads `the name " " cannot be written in MQL: the name is white space alone, which MQL reads as no name`.

A name is written as MQL writes it: `[`, the name with each `]` inside doubled, and `]` ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)). Spaces, punctuation, `'`, `[` and letters of any script stand as they are. Only a name MQL reads as no name is refused, with an `Error::Refused` whose `rule()` is `empty`, `white-space` or `nul`: an empty one, one of white space alone and one holding NUL.

## Streaming rows

A query's rows arrive as the server sends them. Rows wait in a buffer of `Config::with_row_buffer_bytes`, 4 MiB by default, and a full buffer stops the connection reading its socket. So the server waits for a slow reader instead of the program's memory filling, and one row always fits. Dropping `Rows` before the rows ran out cancels the rest of the statement on the server:

```rust title="src/main.rs"
use std::env;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let mut steps = shop
        .query(
            "FROM SERIES 0 TO 1000000 [s]
             SELECT [Value]",
        )
        .await?;
    let mut read = 0;
    while let Some(step) = steps.next().await {
        read += 1;
        if step?.get::<i64>("Value")? == 3 {
            break;
        }
    }
    drop(steps);
    shop.ping().await?;
    println!("read {read} rows, and the connection still answers");
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
read 4 rows, and the connection still answers
```

- `Rows` implements `futures_core::Stream`, so the combinators of `futures` and `tokio-stream` apply to it. The blocking API's `Rows` is an `Iterator`.
- `schema()` describes the result's columns.
- Rows that nobody reads hold up the answers behind them on their connection, so read them to the end or drop them.
- An error that ends a query is returned where the rows are read, and the rows before it are not a result.

## Nested documents

A field can hold an object of fields of its own or an array of values, as the sample products' `[Dimensions]` and `[Tags]` do. A statement writes and reads them as it does any other field. A document literal writes an object as its fields in parentheses and an array as its elements in square brackets, and each value inside them may be a parameter ([document literals](../../MqlReference/document-literals.md)). This program adds a studio monitor with its tags and dimensions, reads it beside two sample products, and deletes it again, so the sample stays as your README made it:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Elements, Object, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (sku, name, tag) = ("AUD-4001", "Studio monitor", "wired");
    let (width, height, depth) = (160, 250, 190);
    shop.execute(mql!(
        "INSERT INTO [Shop].[Products]
           ([Sku]: {sku}, [Name]: {name}, [Price]: 3290, [Stock]: 4, [Tags]: [{tag}],
            [Dimensions]: ([Width]: {width}, [Height]: {height}, [Depth]: {depth}))
         ON CONFLICT DO NOTHING"
    ))
    .await?;

    let products = shop
        .execute(
            "FROM [Shop].[Products]
             WHERE [Sku] STARTSWITH 'AUD' OR [Sku] STARTSWITH 'ELE' OR [Sku] = 'HOM-3002'
             ORDER BY [Sku]
             SELECT [Sku], [Tags], [Dimensions]",
        )
        .await?;
    for product in products.rows() {
        let sku: String = product.get("Sku")?;
        let Elements(tags) = product.get::<Elements<String>>("Tags")?;
        let dimensions: Option<Object> = product.get("Dimensions")?;
        let width = dimensions.as_ref().and_then(|d| d.get("Width"));
        println!("{sku} {tags:?} {width:?}");
    }

    shop.execute(mql!(
        "DELETE FROM [Shop].[Products]
         WHERE [Sku] = {sku}"
    ))
    .await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
AUD-4001 ["wired"] Some(Int32(160))
ELE-2001 ["wireless"] Some(Int32(180))
HOM-3002 [] None
```

- `get` reads an object as a `mnemic::Object` of its fields, in their order, and a `NULL` object as `None` of an `Option<Object>`.
- It reads an array as a `mnemic::Elements<T>` of its elements. No Rust type binds as an object or an array ([binding values](values.md#binding-values)).
- A type of your own reads an object into a struct and an array into a `Vec` ([nested objects and arrays](types.md#nested-objects-and-arrays)).

A path of names reads a field inside an object, such as `[Dimensions].[Width]`, which is NULL where the object is. Selected with `AS`, it is a column of its own. `[]` after an array's name tests its elements, so `[Tags][] = 'wireless'` matches a product any of whose tags is `wireless` ([array queries](../../MqlReference/arrays.md)):

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let tag = "wireless";
    let wireless = shop
        .execute(mql!(
            "FROM [Shop].[Products]
             WHERE [Tags][] = {tag}
             ORDER BY [Sku]
             SELECT [Sku], [Dimensions].[Width] AS [Width]"
        ))
        .await?;
    for product in wireless.rows() {
        let sku: String = product.get("Sku")?;
        let width: Option<i32> = product.get("Width")?;
        println!("{sku} {width:?}");
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
CMP-1102 None
ELE-2001 Some(180)
```

`ALTER` edits an array in its document, element by element in the order its edits are written, without sending the whole array back ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). This one takes `usb-c` off the mouse and gives it `ergonomic` once, however often it runs. A second `ALTER` then puts the tags back as the sample has them:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Elements, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (sku, added, removed) = ("CMP-1102", "ergonomic", "usb-c");
    shop.execute(mql!(
        "UPDATE [Shop].[Products]
         SET (ALTER [Tags] (
           DELETE AS [tag] WHERE [tag] = {added} OR [tag] = {removed},
           APPEND [{added}]))
         WHERE [Sku] = {sku}"
    ))
    .await?;
    let mouse = shop
        .execute(mql!(
            "FROM [Shop].[Products]
             WHERE [Sku] = {sku}
             SELECT [Tags]"
        ))
        .await?;
    let Elements(tags) = mouse.rows()[0].get::<Elements<String>>("Tags")?;
    println!("{tags:?}");

    shop.execute(mql!(
        "UPDATE [Shop].[Products]
         SET (ALTER [Tags] (
           DELETE AS [tag] WHERE [tag] = {added},
           APPEND [{removed}]))
         WHERE [Sku] = {sku}"
    ))
    .await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
["wireless", "ergonomic"]
```

## Request options

Beside a statement, a request can ask for the total number of rows, a page of them and their [read sources](#read-sources) ([request options](../../MqlReference/connecting.md#request-options)). Ask with `with_total_count`, `with_page(offset, limit)` and `with_read_sources` on the `Statement`. None of these changes what the statement computes:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Statement};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let first = Statement::new(
        "FROM [Shop].[Customers]
         ORDER BY [Id]
         SELECT [Name]",
    )
    .with_total_count()
    .with_page(0, 1);
    let page = shop.execute(first).await?;
    let names = page
        .rows()
        .iter()
        .map(|row| row.get::<String>("Name"))
        .collect::<mnemic::Result<Vec<_>>>()?;
    println!("{names:?} of {:?}", page.total_count());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
["Ada Lindqvist"] of Some(3)
```

`total_count()` is there once the rows ran out, and `with_page(offset, limit)` sends at most `limit` of the rows, from `offset` on.

## Read sources

`with_read_sources()` asks the server which read each column of a statement's rows came from ([read sources](../../MqlReference/read-sources.md)). The answer says how each read chose its versions, which collection it read, and where its `Meta.ValidFrom` and `Meta.ValidTo` lie in the rows:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Statement};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let traced = Statement::new(
        "FROM [Shop].[Prices]
         ORDER BY [Sku]
         SELECT [Sku], [Price]",
    )
    .with_read_sources();
    let outcome = shop.execute(traced).await?;
    let sources = outcome
        .schema()
        .and_then(|schema| schema.read_sources.as_ref());
    for read in sources
        .map(|sources| &sources.reads[..])
        .unwrap_or_default()
    {
        println!("a {:?} read", read.mode);
    }
    for entry in sources
        .map(|sources| &sources.entries[..])
        .unwrap_or_default()
    {
        println!("column {:?} from read {:?}", entry.path, entry.reads);
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
a Current read
column [0] from read [0]
column [1] from read [0]
```

- They arrive once, in the result schema's `read_sources`, which is `None` when the request did not ask. A query's `Rows` has them in its `schema()` too.
- Its `reads` hold each read, a `mnemic::protocol::Read`. A read has its `mode`, such as `ReadMode::Current`, `AsOf` an instant or a `Range`, the instant `at` or the `range` it resolved in UTC ticks, its `collection_id`, and the column positions `valid_from` and `valid_to`.
- Its `entries` give each place in the rows by its `path` of column positions, with the `reads` its values came from and whether they were `computed` from several.
- Asking for them changes no row. A statement that reads no rows, such as a write, refuses the request with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported).

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. The handler `Config::with_statement_answered` takes receives each answer, the values among them:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_statement_answered(|answer| {
        println!(
            "{}: {}, {} values",
            answer.mql,
            if answer.succeeded {
                "succeeded"
            } else {
                "failed"
            },
            answer.annotations.len()
        );
    });
    let shop = Connection::connect_with(&config).await?;

    shop.execute("FROM [Shop].[Products]").await?;
    if let Err(missing) = shop.execute("FROM [Shop].[Missing]").await {
        println!("{}", missing.code().unwrap_or("no code"));
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `annotations` maps each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to a `mnemic::AnnotationValue`: `Int`, `Bool` or `Text`.

### Details

- The handler is called once for every statement whose answer arrived, the ones a transaction, a batch and a subscription send for you among them. A statement the client [sends again](several-servers.md#when-another-server-takes-over) is reported for each of its answers, and one whose connection ended before its answer is not.
- It is called before the call that sent the statement returns, or before its rows end. `succeeded` is false for an error the server answered.
- It is called where the client reads the connection, which waits for it. So it returns quickly. What it panics with is dropped. A statement it sends on that connection is refused with an `Error::Refused`, and in the blocking API a call whose timeout passes stops waiting for the handler.
- A `PoolConfig`'s `Config` gives it to every connection of its pool, which call it side by side.
- The client asks for the values when it connects ([features](../../Protocol/connection.md#features)). A server that sets none, or that predates them, answers with none, and `annotations` is empty.

## See also

- [Queries](../../MqlReference/queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT`
- [Parameters](../../MqlReference/parameters.md) — how a statement names its parameters
- [Client conventions](../conventions.md#statements-from-templates) — statements from templates in every client
- [Values](values.md) — the Rust types of MQL's values
- [Your own types](types.md) — rows read into structs
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) — the frame that carries the values, and [statement answers](../conventions.md#statement-answers), the rule every client follows
