# Values

Read every value a row carries as a Rust value that holds it exactly, and bind values that keep their MQL type.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read a row's values

`row.get::<T>(column)` reads a column, named or by its position, as the Rust type `T`. Each MQL type reads as a Rust type that holds its values exactly:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateOnly, DateTime, Uuid};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let orders = shop
        .execute(
            "FROM [Shop].[Orders]
             WHERE [CustomerId] = 3
             SELECT [Id], [Status], [PlacedAt], [DeliverOn]",
        )
        .await?;
    let order = &orders.rows()[0];
    let id: Uuid = order.get("Id")?;
    let status: i64 = order.get("Status")?;
    let placed: DateTime = order.get("PlacedAt")?;
    let deliver_on: Option<DateOnly> = order.get("DeliverOn")?;
    println!("{id}, status {status}");
    println!("placed {placed}, deliver on {deliver_on:?}");
    println!("{}", order.get::<i16>("Status").unwrap_err());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
10000000-0000-4000-8000-000000000004, status 1
placed 2026-03-20T19:30:00.0000000+00:00, deliver on None
mnemic: the column "Status": INT32 does not read as i16
```

A column reads as its own Rust type, or as a wider one that holds every value of it exactly, such as an `INT32` as an `i64` or a `FLOAT32` as an `f64`, and any integer as a `Decimal`. A value that would change, such as an `INT32` read as an `i16`, is refused with an `Error::Refused` rather than truncated, and so is a NULL read as anything but an `Option`:

| MQL type | `mnemic::Value` | Rust |
|---|---|---|
| `BOOL` | `Bool` | `bool` |
| `INT8`, `INT16`, `INT32`, `INT64` | `Int8` to `Int64` | `i8`, `i16`, `i32`, `i64` |
| `FLOAT32`, `FLOAT64` | `Float32`, `Float64` | `f32`, `f64`, their bits unchanged |
| `DECIMAL` | `Decimal` | `mnemic::Decimal`, with its scale and sign |
| `DATETIME` | `DateTime` | `mnemic::DateTime`, the instant and its offset |
| `DATEONLY` | `DateOnly` | `mnemic::DateOnly` |
| `TIMEONLY` | `TimeOnly` | `mnemic::TimeOnly` |
| `GUID` | `Guid` | `mnemic::Uuid` |
| `STRING` | `String` | `String` |
| `BYTES` | `Bytes` | `Vec<u8>` |
| `VECTOR` | `Vector` | `Vec<f32>` |
| `OBJECT` | `Object` | `mnemic::Object`, its fields in their order |
| `ARRAY` | `Array` | `mnemic::Elements<T>` of its elements, which are never NULL |
| a pinned reference | `Pinned` | `mnemic::PinnedReference`, its `key()` and its `revision()` |
| `NULL` | `Null` | `None` of an `Option<T>` |

- A column holds a `mnemic::Value`, an enum of these, and `row.value(column)` gives the `Value` itself. `get` reads it through the trait `mnemic::FromValue`.
- A name finds the column of exactly that name, as a map finds a key, so `row.get::<i32>("id")` finds no column `Id`.
- A value of an enum field is the member's underlying value, an integer or a `Uuid`, never its label ([enums](../../MqlReference/enums.md)). A Rust enum of your own reads it as its member ([enums](types.md#enums)).
- A row of a polymorphic collection holds the base fields as its columns and the fields of its own subtype in `row.extension()`. An enum of your own decodes it as its subtype's variant ([subtypes](types.md#subtypes)).

## Decimals

A `mnemic::Decimal` keeps its scale and its sign, so `2490.00` comes back as `2490.00`, and a `-0.00` as `-0.00`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let price: Decimal = "2490.00".parse()?;
    let read = shop
        .execute(mql!(
            "FROM SERIES 0 TO 1 [s]
             SELECT {price} AS [Price]"
        ))
        .await?;
    let back: Decimal = read.rows()[0].get("Price")?;
    let whole = Decimal::from(2490);
    println!(
        "{back}, scale {}, equal in value: {}, equal: {}",
        back.scale(),
        back.eq_value(&whole),
        back == whole
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2490.00, scale 2, equal in value: true, equal: false
```

- `1.0` and `1.00` are different values that `eq_value` finds equal, as MQL does. `==` compares the scale and the sign too, and `cmp_value` orders by value alone.
- It holds a scale of at most 28 and an unscaled value below 2^96. `parse`, `Decimal::new(mantissa, scale, negative)` and `rescale` refuse a value outside that range.
- No conversion passes it through a binary float. `unscaled()` and `scale()` give its parts, `to_i128()` its integer value when it has one, and `Display` and `parse` its exact text.

## Dates and times

A `mnemic::DateTime` is an instant, in ticks of 100 nanoseconds, and the offset from UTC, in whole minutes, of the wall clock it was written in. Both its instant and its wall clock come back as they were stored:

```rust title="src/main.rs"
use mnemic::{DateOnly, DateTime, TimeOnly};

fn main() -> mnemic::Result<()> {
    let placed: DateTime = "2024-06-15T10:30:45.1234567+02:00".parse()?;
    let utc = placed.with_offset(0)?;
    println!(
        "{placed} {utc} {} {}",
        placed.same_instant(&utc),
        placed == utc
    );
    println!(
        "{} {} {}",
        placed.date(),
        placed.time(),
        placed.offset_minutes()
    );

    let day = DateOnly::from_ymd(2024, 2, 29)?;
    let at: TimeOnly = "12:34:56.7890123".parse()?;
    println!("{day} {at} {}", DateOnly::from_ymd(2024, 2, 30).is_err());
    Ok(())
}
```

It prints:

```text
2024-06-15T10:30:45.1234567+02:00 2024-06-15T08:30:45.1234567+00:00 true false
2024-06-15 10:30:45.1234567 120
2024-02-29 12:34:56.7890123 true
```

- `==` compares the offset as well, `same_instant` and `cmp_instant` the instant alone, and `with_offset` moves it to another offset without changing the instant.
- A `mnemic::DateOnly` is a calendar date and a `mnemic::TimeOnly` a time of day in ticks.
- Each reads and writes ISO 8601 text. `DateOnly::from_ymd`, `TimeOnly::from_hms` and `DateTime::new` refuse a date that does not exist, such as February 30, and a value out of range.
- `from_unix_nanos` and `unix_nanos` convert to and from nanoseconds since the Unix epoch, refusing a fraction finer than the type's tick.

## GUIDs

A `mnemic::Uuid` is the 16 bytes of an RFC 9562 UUID in network order, as every GUID travels. `parse` reads one from text and `Display` writes it, and `from_bytes` and `as_bytes` convert to and from the bytes. With the `uuid` feature, a `uuid::Uuid` binds and reads as a `GUID` as it is.

## Binding values

A parameter's MQL type follows the Rust type of its value, through the trait `mnemic::ToParameter`. This program places an order of a fixed id, reads it back and deletes it again, so the sample stays as your README made it:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateTime, Uuid, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let order: Uuid = "0193f2a1-7b5c-7d11-8e2a-91b7c4d05f13".parse()?;
    let placed: DateTime = "2026-04-01T08:30:00Z".parse()?;
    let customer: i32 = 2;
    shop.execute(mql!(
        "INSERT INTO [Shop].[Orders]
           ([Id]: {order}, [CustomerId]: {customer}, [PlacedAt]: {placed})"
    ))
    .await?;

    let read = shop
        .execute(mql!(
            "FROM [Shop].[Orders]
             WHERE [Id] = {order}
             SELECT [CustomerId], [PlacedAt]"
        ))
        .await?;
    let row = &read.rows()[0];
    println!(
        "{} {}",
        row.get::<i32>("CustomerId")?,
        row.get::<DateTime>("PlacedAt")?
    );

    shop.execute(mql!(
        "DELETE FROM [Shop].[Orders]
         WHERE [Id] = {order}"
    ))
    .await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2 2026-04-01T08:30:00.0000000+00:00
```

| Rust | Parameter |
|---|---|
| `None`, `mnemic::Null` | NULL |
| `bool` | `BOOL` |
| `i8`, `i16`, `i32`, `i64` | `INT8`, `INT16`, `INT32`, `INT64` |
| `isize` | `INT64` |
| `u8`, `u16`, `u32` | `INT16`, `INT32`, `INT64`, the smallest that holds every value |
| `u64`, `usize`, `u128`, `i128` | `DECIMAL` of scale 0, refusing a 128-bit value of 2^96 or more |
| `f32`, `f64` | `FLOAT64`, the same value |
| `str`, `String` | `STRING` |
| `[u8]`, `Vec<u8>` | `BYTES` |
| `[f32]`, `Vec<f32>`, `[f32; N]` | `VECTOR` |
| `Decimal`, `DateTime`, `DateOnly`, `TimeOnly`, `Uuid` | `DECIMAL`, `DATETIME`, `DATEONLY`, `TIMEONLY`, `GUID` |
| `Some(value)`, `&T`, `Box<T>`, `Rc<T>`, `Arc<T>`, `Cow<T>` | what they hold |

- No other type binds, and a statement that binds one does not compile. A `char` or a `[u8; 16]` has no one meaning, and an object or an array is written as a document literal in the text, whose scalars are parameters.
- A `VECTOR` that is empty, longer than 32,768 or holds a NaN or an infinity is refused with an `Error::Refused` before anything is sent.

## Other crates' types

Each of these features adds conversions to and from another crate's types, which bind as parameters and read from columns as the client's own do. Each refuses a value its type cannot hold rather than change it:

| Feature | Types |
|---|---|
| `jiff` | `jiff::Timestamp` and `jiff::ZonedDateTime` bind as `DATETIME`. A `DATETIME` reads as a `ZonedDateTime` in the fixed zone of its offset, or as a `Timestamp` when its offset is zero. `jiff::civil::Date` is `DATEONLY` and `jiff::civil::Time` `TIMEONLY`. |
| `time` | `time::OffsetDateTime` is `DATETIME`, `time::Date` is `DATEONLY` and `time::Time` is `TIMEONLY`. |
| `uuid` | `uuid::Uuid` is `GUID`. |
| `rust_decimal` | `rust_decimal::Decimal` is `DECIMAL`. It has no negative zero, so reading one is refused. |
| `bytes` | `bytes::Bytes` and `bytes::BytesMut` bind as `BYTES`, and `BYTES` reads as `Bytes`. |

Add the feature and the crate, here jiff's:

```shell
cargo add mnemic --features jiff
cargo add jiff
```

A date and time with a fraction finer than 100 nanoseconds, an offset that is no whole number of minutes or beyond ±14:00, a date outside the years 1 to 9999 and a leap second are refused. A type without an offset, such as `jiff::civil::DateTime`, does not bind:

```rust title="src/main.rs"
use std::env;

use jiff::{Timestamp, ZonedDateTime};
use mnemic::{Connection, Error, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let at: Timestamp = "2024-06-15T08:30:00.25Z".parse()?;
    let read = shop
        .execute(mql!(
            "FROM SERIES 0 TO 1 [s]
             SELECT {at} AS [At]"
        ))
        .await?;
    let back: Timestamp = read.rows()[0].get("At")?;
    let zoned: ZonedDateTime = read.rows()[0].get("At")?;
    println!("{back} {zoned} {}", back == at);

    let too_fine: Timestamp = "2024-06-15T08:30:00.000000001Z".parse()?;
    let refused = shop
        .execute(mql!(
            "FROM SERIES 0 TO 1 [s]
             SELECT {too_fine} AS [At]"
        ))
        .await
        .unwrap_err();
    println!(
        "refused before it was sent: {}",
        matches!(refused, Error::Refused(_))
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2024-06-15T08:30:00.25Z 2024-06-15T08:30:00.25+00:00[UTC] true
refused before it was sent: true
```

The refusal's message says why: `the date and time has 1 ns past its second, which is no whole number of 100 ns ticks; round it first`.

## Types of your own

A type of your own binds as a parameter through `ToParameter` and reads from a column through `FromValue`, refusing a value it cannot hold with `mnemic::Error::refused`. A Rust enum of an MQL enum's members does so ([enums](types.md#enums)).

## Rows as structs

`#[derive(FromRow)]` reads a row into a struct of your own, `#[derive(FromObject)]` an object, and an enum that derives either a polymorphic row or value. Each refuses one of another shape ([your own types](types.md#a-collections-type)).

## Rows through serde

With the `serde` feature, `row.deserialize::<T>()` reads a row into any type that implements `serde::Deserialize`: a struct or a map by the columns' names, compared as written, or a tuple by their order. Add the feature and serde's derive:

```shell
cargo add mnemic --features serde
cargo add serde --features derive
```

The type decides its own shape, as serde does, so a column it does not name is skipped unless it says `#[serde(deny_unknown_fields)]`. Every value is handed over exactly, and a type that cannot hold it refuses it rather than change it:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal};
use serde::Deserialize;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "PascalCase")]
struct Line {
    sku: String,
    quantity: i64,
    #[serde(deserialize_with = "mnemic::serde::parsed")]
    unit_price: Decimal,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let read = shop
        .execute(
            "FROM [Shop].[Lines]
             WHERE [OrderId] = '10000000-0000-4000-8000-000000000001'
             ORDER BY [Sku]
             SELECT [Sku], [Quantity], [UnitPrice]",
        )
        .await?;
    for row in read.rows() {
        let line: Line = row.deserialize()?;
        println!("{} x{} at {}", line.sku, line.quantity, line.unit_price);
    }

    let first = &read.rows()[0];
    let (sku, quantity, price): (String, i32, String) = first.deserialize()?;
    println!("{sku} {quantity} {price}");
    println!("{}", first.deserialize::<(String, i32, f64)>().unwrap_err());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
CMP-1102 x2 at 690
ELE-2001 x1 at 2490
CMP-1102 2 690
mnemic: DECIMAL does not read as an f64 exactly; read it as a wider or exact type
```

- An integer arrives at its own width, and a narrower integer type refuses it when the value does not fit. A float arrives as itself, and a float type refuses it when it cannot hold it exactly.
- A `DECIMAL`, a `GUID`, a `DATETIME`, a `DATEONLY` and a `TIMEONLY` arrive as their exact text, which a `String` holds. `#[serde(deserialize_with = "mnemic::serde::parsed")]` reads it as the client's own type, or `parsed_option` when it may be NULL. A binary float refuses a `DECIMAL`.
- `BYTES` arrive as bytes, which a type that takes bytes reads, such as `serde_bytes::ByteBuf`. A `VECTOR` and an `ARRAY` arrive as sequences, an array's elements never NULL, and an `OBJECT` as a map of its fields.
- A pinned reference arrives as a map of its `key` and its `revision`, and NULL as `None`.
- `mnemic::serde::from_value` reads one `Value` the same way.

## See also

- [Values](../../Protocol/values.md) in the protocol — how each type travels
- [Parameters](../../MqlReference/parameters.md) — the parameters a statement names
- [Your own types](types.md) — rows read into structs of your own
- [Queries](queries.md) — statements and their parameters
