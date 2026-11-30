# Temporal collections

Read what a document held at any instant, list its versions, and schedule a change to take effect later.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

A temporal collection keeps every version of each document. A version is valid from one instant until the next version takes over, so the collection answers what a document was at any instant. `[Shop].[Prices]` is temporal: it holds each product's price over time ([temporal queries](../../MqlReference/temporal.md)).

## Read the past

`AS OF` reads the versions valid at an instant, and a query without it reads the versions valid now. An instant is a `DATETIME` parameter, such as a `mnemic::DateTime`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateTime, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (sku, february): (&str, DateTime) = ("ELE-2001", "2026-02-01T00:00:00Z".parse()?);
    let then = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
               AS OF {february}
             WHERE [Sku] = {sku}
             SELECT [Price]"
        ))
        .await?;
    let now = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
             WHERE [Sku] = {sku}
             SELECT [Price]"
        ))
        .await?;
    println!(
        "{} on 1 February, {} now",
        then.rows()[0].get::<Decimal>("Price")?,
        now.rows()[0].get::<Decimal>("Price")?
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2690 on 1 February, 2490 now
```

An instant is also a `DATETIME` of the `jiff` or `time` feature's crate ([other crates' types](values.md#other-crates-types)), or an [instant expression](../../MqlReference/temporal.md#instant-expressions) the server works out, such as `DATEADD('MONTH', -6, NOW)`, six months before the statement runs.

## List a document's versions

Every row of a temporal collection carries the instants its version is valid between in its `Meta` column: `ValidFrom`, where the version starts, and `ValidTo`, where it ends. `IN BETWEEN` reads every version that overlaps a range, so a range from the first instant to the last lists all of a document's versions:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateTime, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let sku = "CMP-1102";
    let versions = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
               IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
             WHERE [Sku] = {sku}
             ORDER BY [Meta].[ValidFrom]
             SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To]"
        ))
        .await?;
    for version in versions.rows() {
        let price: Decimal = version.get("Price")?;
        let from: DateTime = version.get("From")?;
        match version.get::<Option<DateTime>>("To")? {
            Some(to) => println!("{price} from {from} to {to}"),
            None => println!("{price} from {from} on"),
        }
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
790 from 2026-01-01T00:00:00.0000000+00:00 to 2026-02-15T00:00:00.0000000+00:00
690 from 2026-02-15T00:00:00.0000000+00:00 on
```

- `ValidTo` is NULL for a version without an end, so it reads as an `Option<DateTime>`, as the `valid_from` and `valid_to` of a `mnemic::Meta` do.
- `ORDER BY [Meta].[ValidFrom]` puts the oldest version first.
- A range between two instants is half-open: `IN BETWEEN @from AND @to` reads a version valid at any instant from `@from` up to, but not including, `@to`.

## Write versions

A document inserted without an instant is valid from the moment it is written, and `VALID FROM` gives the instant its first version starts at. `VALID FROM … TO …` writes a version over a range of its own, in place of what the document held then, and leaves its versions before and after the range as they were ([INSERT](../../MqlReference/dml.md#insert)). This program gives the coffee set a price for the summer, from May until September, and a sale in July:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateTime, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let sku = "HOM-3001";
    shop.execute(mql!(
        "INSERT INTO [Shop].[Prices] ([Sku]: {sku}, [Price]: 540)
           VALID FROM '2026-05-01T00:00:00Z' TO '2026-09-01T00:00:00Z'"
    ))
    .await?;
    shop.execute(mql!(
        "INSERT INTO [Shop].[Prices] ([Sku]: {sku}, [Price]: 450)
           VALID FROM '2026-07-01T00:00:00Z' TO '2026-08-01T00:00:00Z'"
    ))
    .await?;

    let versions = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
               IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
             WHERE [Sku] = {sku}
             ORDER BY [Meta].[ValidFrom]
             SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To]"
        ))
        .await?;
    for version in versions.rows() {
        let price: Decimal = version.get("Price")?;
        let from: DateTime = version.get("From")?;
        let to: DateTime = version.get("To")?;
        println!("{price} from {} to {}", from.date(), to.date());
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
540 from 2026-05-01 to 2026-07-01
450 from 2026-07-01 to 2026-08-01
540 from 2026-08-01 to 2026-09-01
```

The sale splits the summer's version in two, and the program writes the same three however often it runs. No price of the coffee set is valid now, so the sample's current prices stay as your README made them. Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there.

## Schedule a change

<a id="scheduling-a-change"></a>

An update given `VALID FROM` takes effect at that instant instead. The version valid then ends at it, and the new one lasts as long as that one would have:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateTime, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (sku, price) = ("ELE-2001", Decimal::from(2290));
    shop.execute(mql!(
        "UPDATE [Shop].[Prices]
         SET ([Price]: {price})
         WHERE [Sku] = {sku}
         VALID FROM DATEADD('MONTH', 1, NOW)"
    ))
    .await?;

    let now = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
             WHERE [Sku] = {sku}
             SELECT [Price]"
        ))
        .await?;
    let later = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
               AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
             WHERE [Sku] = {sku}
             SELECT [Price], [Meta].[ValidFrom] AS [From]"
        ))
        .await?;
    println!(
        "{} now, {} next month",
        now.rows()[0].get::<Decimal>("Price")?,
        later.rows()[0].get::<Decimal>("Price")?
    );

    let scheduled: DateTime = later.rows()[0].get("From")?;
    shop.execute(mql!(
        "CANCEL VERSION AT {scheduled} FROM [Shop].[Prices]
         WHERE [Sku] = {sku}
         UPDATE PREVIOUS VALID TO NULL"
    ))
    .await?;
    let kept = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
               AS OF {scheduled}
             WHERE [Sku] = {sku}
             SELECT [Price]"
        ))
        .await?;
    println!(
        "{} next month once cancelled",
        kept.rows()[0].get::<Decimal>("Price")?
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way. A version that has not taken effect yet can be called off, as the program does at its end:

- `CANCEL VERSION AT` the version's instant removes it ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)).
- `UPDATE PREVIOUS VALID TO NULL` lets the version before it run on without an end, as it did before the change was scheduled.
- A version that already took effect cannot be cancelled. An update writes the next one, and [`DELETE`](#ending-a-document) ends the document.

## End a document

<a id="ending-a-document"></a>

`DELETE` ends the document's current version at the moment it runs and keeps its history, so a read at an earlier instant still finds it. Here the instant is the one the bottle's price began at, which the program reads and binds as a parameter:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateTime, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let sku = "OUT-4002";
    shop.execute(mql!(
        "INSERT INTO [Shop].[Prices] ([Sku]: {sku}, [Price]: 320)"
    ))
    .await?;
    let bottle = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
             WHERE [Sku] = {sku}
             SELECT [Meta].[ValidFrom] AS [From]"
        ))
        .await?;
    let began: DateTime = bottle.rows()[0].get("From")?;

    shop.execute(mql!(
        "DELETE FROM [Shop].[Prices]
         WHERE [Sku] = {sku}"
    ))
    .await?;

    let gone = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
             WHERE [Sku] = {sku}"
        ))
        .await?;
    let kept = shop
        .execute(mql!(
            "FROM [Shop].[Prices]
               AS OF {began}
             WHERE [Sku] = {sku}
             SELECT [Price]"
        ))
        .await?;
    println!(
        "gone now: {}, {} when it began",
        gone.rows().is_empty(),
        kept.rows()[0].get::<Decimal>("Price")?
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
gone now: true, 320 when it began
```

## See also

- [Temporal queries](../../MqlReference/temporal.md) — `AS OF`, `IN BETWEEN` and instant expressions
- [Insert, update and delete](../../MqlReference/dml.md) — `VALID FROM` on each write
- [Values](values.md#dates-and-times) — `mnemic::DateTime` and its offset
