# Values

Read every value a row carries as a Go value that holds it exactly, and bind values as parameters of the MQL type you mean.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read a row's values

| MQL type | Go |
|---|---|
| `BOOL` | `bool` |
| `INT8`, `INT16`, `INT32`, `INT64` | `int8`, `int16`, `int32`, `int64` |
| `FLOAT32`, `FLOAT64` | `float32`, `float64` |
| `DECIMAL` | `mnemic.Decimal`, with its scale |
| `DATETIME` | `time.Time`, in a fixed zone of its offset |
| `DATEONLY` | `mnemic.DateOnly` |
| `TIMEONLY` | `mnemic.TimeOnly` |
| `GUID` | `mnemic.UUID` |
| `STRING` | `string` |
| `BYTES` | `[]byte` |
| `VECTOR` | `[]float32` |
| `OBJECT` | `mnemic.Object`, its fields in their order |
| `ARRAY` | `[]any` of its elements, none of them `nil` |
| a pinned reference | `mnemic.PinnedReference`, its `Key` and its `Revision` |
| `NULL` | `nil` |

Every conversion that could change a value is a call your program makes. `Scan` and `ScanStruct` copy a value into a variable of its own Go type, of a type defined over it, or of a wider type that holds every value of it exactly:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	rows, err := shop.Query(ctx, `
		FROM [Shop].[Customers]
		WHERE [Id] = 1
		SELECT [Id], [Name], [Since]`)
	if err != nil {
		log.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var name string
		var since mnemic.DateOnly
		if err := rows.Scan(&id, &name, &since); err != nil {
			log.Fatal(err)
		}
		fmt.Println(id, name, since)
	}
	if err := rows.Err(); err != nil {
		log.Fatal(err)
	}

	_, err = mnemic.QueryAs[int8](ctx, shop, `
		FROM [Shop].[Customers]
		WHERE [Id] = 1
		SELECT [Id]`)
	fmt.Println(err)
}
```

It prints:

```text
1 Ada Lindqvist 2024-03-14
mnemic: column 0 (Id): an INT32 value cannot be scanned into a Go value of type int8 without a loss
```

The `INT32` key reads into an `int64`, which holds every `INT32`. A value that would change is refused rather than truncated, as the key is for an `int8`, which holds fewer values than an `INT32`. NULL needs a variable that can hold it: a pointer, which it sets to `nil`, a slice, a map, an interface or `any`.

- An `ARRAY` reads into a slice of its elements' type and an `OBJECT` into a struct ([nested objects and arrays](types.md#nested-objects-and-arrays)).
- A value of an enum field is the member's underlying value, an integer or a `mnemic.UUID`, never its label ([enums](../../MqlReference/enums.md)). A type of your own reads it as a member ([enums of your own](types.md#enums)).
- A row of a collection with subtypes holds the base fields as its columns and the fields of its own subtype in `row.Extension()`. An interface of your own decodes it as its subtype's struct ([subtypes](types.md#subtypes)).

## Decimals

A `mnemic.Decimal` keeps its scale, so `1.0` and `1.00` are different values that `Cmp` finds equal, as in MQL. It keeps its sign too, so a `-0.00` stored comes back as `-0.00`. `==` compares the scale and the sign as well:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	prices, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Sku] = @sku
		SELECT [Price] * @rate AS [Scaled]`,
		mnemic.NamedArgs{"sku": "ELE-2001", "rate": mnemic.MustParseDecimal("1.00")})
	if err != nil {
		log.Fatal(err)
	}
	price, whole := prices[0], mnemic.DecimalFromInt64(2490)
	fmt.Println(price, price.Scale(), price.Cmp(whole) == 0, price == whole)
}
```

It prints:

```text
2490.00 2 true false
```

A `Decimal` holds a scale of at most 28 and an unscaled value below 2^96, and `ParseDecimal`, `NewDecimal` and `Rescale` refuse a value outside that range. No conversion passes it through a binary float: `Rat` and `Unscaled` give it to `math/big`, and `Int64` returns its integer value when it has one.

## Dates and times

A `DATETIME` is a `time.Time` in a fixed zone of the offset it was written in, `time.UTC` for an offset of zero, so its instant and its wall clock both come back as they were stored. A `mnemic.DateOnly` is a calendar date and a `mnemic.TimeOnly` a time of day in ticks. Each reads and writes ISO 8601 text and converts to and from `time.Time`:

```go title="main.go"
package main

import (
	"fmt"
	"log"
	"time"

	mnemic "mnemic.io/go"
)

func main() {
	placed, err := time.Parse(time.RFC3339Nano, "2024-06-15T10:30:45.1234567+02:00")
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(placed.Format(time.RFC3339Nano), placed.UTC())

	day, err := mnemic.ParseDateOnly("2024-02-29")
	if err != nil {
		log.Fatal(err)
	}
	at, err := mnemic.ParseTimeOnly("12:34:56.7890123")
	if err != nil {
		log.Fatal(err)
	}
	today, err := mnemic.DateOnlyOf(time.Date(2024, 6, 15, 23, 30, 0, 0, time.UTC))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(day, day.Time(time.UTC).Weekday(), at, at.Duration(), today)
}
```

It prints:

```text
2024-06-15T10:30:45.1234567+02:00 2024-06-15 08:30:45.1234567 +0000 UTC
2024-02-29 Thursday 12:34:56.7890123 12h34m56.7890123s 2024-06-15
```

- A `time.Time` binds with its own offset. It is refused when it holds a fraction finer than 100 nanoseconds, the type's tick, or an offset that is not a whole number of minutes. `t.Round(100 * time.Nanosecond)` and `t.In(zone)` are the conversions that change it.
- `DateOnlyOf` and `TimeOnlyOf` take the date and the time of day of a `time.Time`'s wall clock in its own location.
- `NewDateOnly` and `NewTimeOnly` refuse a date that does not exist, such as February 30, and a time out of range.

## GUIDs

A `mnemic.UUID` is the 16 bytes of an RFC 9562 UUID in network order, as every GUID travels. `ParseUUID` reads one from text and `String` writes it. It converts to and from any other `[16]byte` type, such as a UUID package's own, by a plain conversion, and such a type binds as a `GUID` as it is.

## Binding values

A parameter's MQL type follows the Go type of its value:

| Go | Parameter |
|---|---|
| `nil`, a nil pointer, a nil slice | NULL |
| `bool` | `BOOL` |
| `int8`, `int16`, `int32`, `int64` | `INT8`, `INT16`, `INT32`, `INT64` |
| `int` | `INT64` |
| `uint8`, `uint16`, `uint32` | `INT16`, `INT32`, `INT64`, the smallest that holds every value |
| `uint`, `uint64` | `DECIMAL` of scale 0 |
| `float32`, `float64` | `FLOAT64`, the same value |
| `string` | `STRING` |
| `[]byte` | `BYTES` |
| `mnemic.Decimal` | `DECIMAL`, with its scale |
| `mnemic.UUID`, any `[16]byte` array | `GUID` |
| `time.Time` | `DATETIME`, with its offset |
| `mnemic.DateOnly`, `mnemic.TimeOnly` | `DATEONLY`, `TIMEONLY` |
| `[]float32` | `VECTOR` |
| a pointer | its element |

A defined type binds as the type it is defined over, so a value of `type sku string` binds as a `STRING`. This program binds a `time.Time` as a `DATETIME` and a `mnemic.DateOnly` as a `DATEONLY`, then a map, which is refused before anything is sent:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"time"

	mnemic "mnemic.io/go"
)

type placed struct {
	Id        mnemic.UUID
	PlacedAt  time.Time
	DeliverOn *mnemic.DateOnly
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	deadline, err := mnemic.ParseDateOnly("2026-03-15")
	if err != nil {
		log.Fatal(err)
	}
	orders, err := mnemic.QueryAs[placed](ctx, shop, `
		FROM [Shop].[Orders]
		WHERE [PlacedAt] >= @from AND [DeliverOn] <= @deadline
		ORDER BY [PlacedAt]
		SELECT [Id], [PlacedAt], [DeliverOn]`,
		mnemic.NamedArgs{"from": time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC), "deadline": deadline})
	if err != nil {
		log.Fatal(err)
	}
	for _, o := range orders {
		fmt.Println(o.Id, o.PlacedAt.Format(time.RFC3339), *o.DeliverOn)
	}

	_, err = shop.Exec(ctx, `
		FROM [Shop].[Orders]
		WHERE [Id] = @id`,
		mnemic.Named("id", map[string]any{"Id": orders[0].Id}))
	var refused *mnemic.BindingError
	fmt.Println(errors.As(err, &refused), refused.Name)
}
```

It prints:

```text
10000000-0000-4000-8000-000000000001 2026-03-02T09:15:00Z 2026-03-05
10000000-0000-4000-8000-000000000002 2026-03-10T14:40:00Z 2026-03-14
true id
```

A map, a struct, any other slice and any other type have no parameter type. Each is refused with a `*mnemic.BindingError` before anything is sent: write an object or an array as a document literal in the text, whose values are parameters ([nested documents](queries.md#nested-documents)). These are refused the same way:

- text that is not valid UTF-8;
- a `VECTOR` that is empty, longer than 32,768, or holds a NaN or an infinity;
- a `time.Time` the type cannot hold exactly.

## Types of your own

A type of your own decodes a value its own way with a `ScanMnemicValue` method, or a whole row with a `ScanMnemicRow` method, as [a type that decodes itself](types.md#a-type-that-decodes-itself) shows. [Your own types](types.md) holds the structs, enums and subtypes a program reads rows into.

## See also

- [Values](../../Protocol/values.md) — how each value travels
- [Parameters](../../MqlReference/parameters.md) — what a parameter can stand for in MQL
- [Your own types](types.md) — structs, enums and subtypes
