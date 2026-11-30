# Your own types

Read rows into structs of your own, which refuse a row of another shape rather than read it into the wrong fields.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read the columns a SELECT names

A struct that derives `FromRow` reads a row whose columns are its fields. Here the `SELECT` names the columns, and `#[mnemic(rename_all = "PascalCase")]` reads the field `sku` from the column `Sku`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal, FromRow};

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Product {
    sku: String,
    name: String,
    price: Decimal,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let products: Vec<Product> = shop
        .execute(
            "FROM [Shop].[Products]
             WHERE [Price] < 1000
             ORDER BY [Sku]
             SELECT [Sku], [Name], [Price]",
        )
        .await?
        .decode()?;
    for product in &products {
        println!("{} {}: {}", product.sku, product.name, product.price);
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
CMP-1102 Ergonomic mouse: 690
HOM-3001 Pour-over coffee set: 540
HOM-3002 Ceramic mug set: 290
```

`outcome.decode::<T>()` reads every row of an outcome, and `row.decode::<T>()` one row, such as each row `query` streams. A field reads its column through `FromValue`, as `get` does ([values](values.md)).

## A collection's type

<a id="the-whole-row"></a>

A query without a `SELECT` returns every field and the `Meta` column, which holds the version's metadata. A struct for that row has a field for each, and `meta` reads as a `mnemic::Meta`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, DateOnly, FromRow, Meta};

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Customer {
    id: i32,
    name: String,
    email: Option<String>,
    country: String,
    since: DateOnly,
    meta: Meta,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let mut rows = shop
        .query(
            "FROM [Shop].[Customers]
             ORDER BY [Id]",
        )
        .await?;
    while let Some(row) = rows.next().await {
        let customer = row?.decode::<Customer>()?;
        println!(
            "{} {} {:?}, {} since {}, revision {}",
            customer.id,
            customer.name,
            customer.email,
            customer.country,
            customer.since,
            customer.meta.revision
        );
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
1 Ada Lindqvist Some("ada@example.com"), SE since 2024-03-14, revision 1
2 Bruno Costa Some("bruno@example.com"), PT since 2025-01-09, revision 1
3 Chen Wei None, SE since 2025-06-30, revision 1
```

A field whose column may be NULL is an `Option`. It reads NULL as `None`. `Meta`'s fields include the version's `revision`, its `created_at` and, for a temporal collection, `valid_from` and `valid_to` ([temporal collections](temporal.md)).

A struct whose fields leave a column out refuses the whole row. The refusal names the column no field takes, and either fix reads the row: name the struct's columns in a `SELECT`, or give the struct a field for every column, `Meta` among them, as `Customer` does:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, FromRow};

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Named {
    id: i32,
    name: String,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let whole = shop
        .execute(
            "FROM [Shop].[Customers]
             ORDER BY [Id]",
        )
        .await?;
    println!("{}", whole.decode::<Named>().unwrap_err());

    let named: Vec<Named> = shop
        .execute(
            "FROM [Shop].[Customers]
             ORDER BY [Id]
             SELECT [Id], [Name]",
        )
        .await?
        .decode()?;
    println!("{} customers named", named.len());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
mnemic: the row has the column "Email", which no field of Named takes
3 customers named
```

### Details

- Each column fills the field of exactly its name, or else the field of its name as MQL compares names, so a column `sku` fills a field that reads `Sku`. The columns' order is not checked ([decoding rows into models](../conventions.md#decoding-rows-into-models)).
- `#[mnemic(rename = "…")]` on a field names its column when the field's own name is not it.
- `#[mnemic(rename_all = "…")]` on the struct names every other field's column by one rule, which reads the field's name as words between its `_`s. A rule of another name does not compile:

| Rule | `unit_price` reads the column |
|---|---|
| `PascalCase` | `UnitPrice` |
| `camelCase` | `unitPrice` |
| `snake_case` | `unit_price`, the name as it is |
| `lowercase` | `unitprice` |
| `UPPERCASE` | `UNITPRICE` |
| `SCREAMING_SNAKE_CASE` | `UNIT_PRICE` |

- A struct names each column once, so two fields whose columns are one name as MQL compares names, such as `Sku` and `SKU`, do not compile.
- NULL in a field that is no `Option` refuses the row.
- The derive comes with the crate and has no dependency of its own.
- With the `serde` feature, `row.deserialize::<T>()` reads a row into a `serde::Deserialize` type by serde's rules instead, which decide its shape ([rows through serde](values.md#rows-through-serde)).

## Nested objects and arrays

`#[derive(FromObject)]` reads an `OBJECT`'s fields into a struct of your own by the rule a row's columns follow. A field of that struct's type holds a nested object, and an `Option` of it one that may be NULL. `#[mnemic(array)]` on a `Vec<T>` field reads an `ARRAY` of `T`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, FromObject, FromRow};

#[derive(Debug, FromObject)]
#[mnemic(rename_all = "PascalCase")]
struct Dimensions {
    width: i32,
    height: i32,
    depth: i32,
}

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Product {
    sku: String,
    #[mnemic(array)]
    tags: Vec<String>,
    dimensions: Option<Dimensions>,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let products: Vec<Product> = shop
        .execute(
            "FROM [Shop].[Products]
             WHERE [Sku] STARTSWITH 'CMP' OR [Sku] STARTSWITH 'ELE'
             ORDER BY [Sku]
             SELECT [Sku], [Tags], [Dimensions]",
        )
        .await?
        .decode()?;
    for product in &products {
        let size = match &product.dimensions {
            Some(d) => format!("{} x {} x {}", d.width, d.height, d.depth),
            None => "no dimensions".to_owned(),
        };
        println!("{}: {}; {}", product.sku, product.tags.join(", "), size);
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
CMP-1101: usb-c; no dimensions
CMP-1102: wireless, usb-c; no dimensions
ELE-2001: wireless; 180 x 200 x 80
```

- `#[mnemic(array = 2)]` reads an array of arrays as a `Vec<Vec<T>>`. Without the attribute, a `Vec<u8>` is `BYTES` and a `Vec<f32>` a `VECTOR`.
- An array's elements are never NULL, so `T` is never an `Option`, and a field that makes it one does not compile.
- An array that may be NULL is an `Option<Vec<T>>`, which reads NULL as `None` and an empty array as an empty `Vec`, never as `None`.
- A named type ([composite types](../../MqlReference/composite-types.md)) is an object of the same fields wherever a field is declared with it, so write its struct once and name it in every such field.
- [Nested documents](queries.md#nested-documents) writes objects and arrays, filters on an array's elements and edits an array in its document.

## Enums

A field of an MQL enum holds a member's value, an integer or a GUID, never its label ([enums](../../MqlReference/enums.md)). So a Rust enum of your own reads and binds the value: `[Shop].[Orders]`'s `[Status]` holds a member of `[Shop].[OrderStatus]`, which `OrderStatus` names by its labels:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Error, FromRow, FromValue, Param, ToParameter, Uuid, Value, mql};

/// [Shop].[OrderStatus]: a row holds a member's value, never its label.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum OrderStatus {
    Placed,
    Paid,
    Shipped,
    Delivered,
    Cancelled,
}

impl OrderStatus {
    /// The member's value, as a row holds it.
    const fn value(self) -> i32 {
        match self {
            Self::Placed => 1,
            Self::Paid => 2,
            Self::Shipped => 3,
            Self::Delivered => 4,
            Self::Cancelled => 5,
        }
    }
}

impl FromValue for OrderStatus {
    fn from_value(value: &Value) -> mnemic::Result<Self> {
        match i32::from_value(value)? {
            1 => Ok(Self::Placed),
            2 => Ok(Self::Paid),
            3 => Ok(Self::Shipped),
            4 => Ok(Self::Delivered),
            5 => Ok(Self::Cancelled),
            other => Err(Error::refused(format!(
                "{other} is no member of [Shop].[OrderStatus]"
            ))),
        }
    }
}

impl ToParameter for OrderStatus {
    fn to_parameter(&self) -> mnemic::Result<Param> {
        Ok(Param::Int32(self.value()))
    }
}

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Order {
    id: Uuid,
    status: OrderStatus,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let delivered = OrderStatus::Delivered;
    let open: Vec<Order> = shop
        .execute(mql!(
            "FROM [Shop].[Orders]
             WHERE [CustomerId] = 1 AND [Status] <> {delivered}
             ORDER BY [PlacedAt]
             SELECT [Id], [Status]"
        ))
        .await?
        .decode()?;
    for order in &open {
        println!("{} {:?}", order.id, order.status);
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
10000000-0000-4000-8000-000000000003 Paid
```

- `FromValue` reads a value of the enum's underlying type and returns the member it names. It refuses any other with `mnemic::Error::refused`, as it refuses a member a later migration adds until the enum gains its variant.
- `ToParameter` binds a member as its value, the `mnemic::Param` of the underlying type.
- Every type of your own reads from a column and binds as a parameter this way, so a program keeps its own representation of a value without a conversion step after every query. A field of such a type refuses its row as a field of the client's own types does, naming the field.
- A `GUID` enum reads and binds its members' values as `mnemic::Uuid`s, its `Param::Guid`, the same way.

## Subtypes

A polymorphic collection holds documents of several subtypes, and each row names its subtype in its discriminator column, `_type` ([subtypes](../../MqlReference/polymorphism.md)). `[Shop].[Payments]` holds payments by card and by invoice:

```rust title="src/main.rs"
use std::env;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let payments = shop
        .execute(
            "FROM [Shop].[Payments]
             ORDER BY [Amount]
             SELECT [_type], [Amount]",
        )
        .await?;
    for payment in payments.rows() {
        println!(
            "{} {}",
            payment.get::<String>("_type")?,
            payment.get::<mnemic::Decimal>("Amount")?
        );
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
card 690
invoice 1490
card 3870
```

Its rows are an enum of your own, a variant per subtype, each holding a struct of that subtype's rows. The compiler checks that a `match` covers every variant. This one reads `amount`, which every payment has, and the field only its subtype has. `#[allow(dead_code)]` lets a struct hold the columns nothing reads:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal, FromRow, Meta, Uuid};

#[derive(FromRow)]
#[allow(dead_code)]
#[mnemic(rename_all = "PascalCase")]
struct CardPayment {
    #[mnemic(rename = "_type")]
    r#type: String,
    id: Uuid,
    order_id: Uuid,
    amount: Decimal,
    last4: String,
    meta: Meta,
    envelope: Vec<u8>,
}

#[derive(FromRow)]
#[allow(dead_code)]
#[mnemic(rename_all = "PascalCase")]
struct InvoicePayment {
    #[mnemic(rename = "_type")]
    r#type: String,
    id: Uuid,
    order_id: Uuid,
    amount: Decimal,
    due_days: i32,
    meta: Meta,
    envelope: Vec<u8>,
}

#[derive(FromRow)]
#[mnemic(discriminator = "_type")]
enum Payment {
    #[mnemic(subtype = "card")]
    Card(CardPayment),
    #[mnemic(subtype = "invoice")]
    Invoice(InvoicePayment),
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let payments: Vec<Payment> = shop
        .execute(
            "FROM [Shop].[Payments]
             ORDER BY [Amount]",
        )
        .await?
        .decode()?;
    for payment in &payments {
        match payment {
            Payment::Card(card) => {
                println!("{} by card ending {}", card.amount, card.last4);
            }
            Payment::Invoice(invoice) => {
                println!("{} due in {} days", invoice.amount, invoice.due_days);
            }
        }
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
690 by card ending 1881
1490 due in 30 days
3870 by card ending 4242
```

- The enum derives `FromRow`, with `#[mnemic(discriminator = "_type")]` on it and `#[mnemic(subtype = "…")]` on each variant.
- Decoding a row reads its discriminator first: the column of exactly that name, or else the first of its name as MQL compares names. It returns the variant whose subtype it names by the same comparison, and refuses a row without it, with one that is no `STRING` or naming a subtype no variant names.
- Each struct derives `FromRow` too and has a field for every column its subtype's rows have: the subtype's own fields after the ones every subtype has, including `_type`, `Meta` and `Envelope`, the stored envelope. A row with a column no field takes is refused, so a struct of one subtype refuses a row of another.
- `#[derive(FromObject)]` on an enum reads a polymorphic field's values the same way.
- An enum without its discriminator, a variant without its subtype or holding other than one struct, and two variants of one subtype as MQL compares names do not compile.
- [Code generation](codegen.md#subtypes) writes the same enum and structs for the same payments from the catalog.

## When a row has another shape

A row of another shape is refused with an `Error::Refused` that names the first place it differs, its names before any of its values. Every Mnemic client checks in this order ([decoding rows into models](../conventions.md#decoding-rows-into-models)):

1. For an enum of a polymorphic collection's rows, the row's discriminator: missing, no `STRING` or naming no subtype a variant names ([subtypes](#subtypes)).
2. A column, in the row's order, that no field takes, or whose field a column before it filled, so the first of two columns of one name keeps the field.
3. A field, in the struct's order, that no column fills, as a `SELECT` that leaves columns out gives.
4. Field by field in the struct's order, a value its field's type cannot hold, NULL in a field that is no `Option`, or a value no member of an enum type names. A nested object's names come again before its values.

The message names the struct and, for a value, its field, such as `Priced.Price`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, Decimal, FromRow};

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Stocked {
    sku: String,
    price: Decimal,
    stock: i32,
}

#[derive(Debug, FromRow)]
#[mnemic(rename_all = "PascalCase")]
struct Priced {
    sku: String,
    price: i64,
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let projected = shop
        .execute(
            "FROM [Shop].[Products]
             WHERE [Sku] = 'ELE-2001'
             SELECT [Sku], [Price]",
        )
        .await?;
    println!("{}", projected.decode::<Stocked>().unwrap_err());
    println!("{}", projected.decode::<Priced>().unwrap_err());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
mnemic: the row has no column "Stock", which Stocked reads
mnemic: Priced.Price: DECIMAL does not read as i64
```

A struct is held to each row as it is decoded, never to the catalog. A migration that changes a collection's shape makes its rows refuse a struct that does not describe them, at the first place they differ, rather than decode wrongly. A field the migration adds is a column no field takes, until the struct gains a field for it.

## See also

- [Client conventions](../conventions.md#decoding-rows-into-models) — how every client matches columns to fields
- [Subtypes](../../MqlReference/polymorphism.md) — polymorphic collections in MQL
- [Enums](../../MqlReference/enums.md) — enum members and their values
- [Code generation](codegen.md) — the same types written from the catalog
- [Values](values.md) — the Rust types each column reads as
