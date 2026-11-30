# Your own types

Read rows as values of Go types you write: structs whose fields are the columns, nested structs, enums and subtypes.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read the columns a SELECT names

Give a struct a field for each column a `SELECT` names, and `QueryAs` reads every row into it. A struct is held to each row's shape, so the same struct refuses a row with a column it has no field for. This program reads one query that fits the struct and one that does not:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// product is a row of a SELECT of these three columns.
type product struct {
	Sku   string
	Name  string
	Price mnemic.Decimal
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	products, err := mnemic.QueryAs[product](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Price] >= @minimum
		ORDER BY [Sku]
		SELECT [Sku], [Name], [Price]`,
		mnemic.Named("minimum", mnemic.DecimalFromInt64(1000)))
	if err != nil {
		log.Fatal(err)
	}
	for _, p := range products {
		fmt.Printf("%s: %s, %s\n", p.Sku, p.Name, p.Price)
	}

	_, err = mnemic.QueryAs[product](ctx, shop, "FROM [Shop].[Products]")
	fmt.Println(err)
}
```

It prints:

```text
CMP-1101: Mechanical keyboard, 1490
ELE-2001: Aurora headphones, 2490
mnemic: the column "Stock" has no field in main.product
```

A query without a `SELECT` returns every field of the collection and, after them, `Meta`. A struct of three fields refuses such a row at the first column it has no field for. There are two fixes:

- Name the columns the struct has in a `SELECT`, as the first query does.
- Give the struct a field for every column, including `Meta`, as [a collection's type](#a-collections-type) does.

`QueryAs` runs a statement and reads every row into a slice. `CollectRows` and `RowsAs` do the same for rows already open, and `mnemic.ScanStruct` copies one row into a struct. A result of one column reads into a slice of that column's type, as `QueryAs[string]` does.

## A collection's type

A struct with a field for each of a collection's fields, and a field `Meta` of type `mnemic.Meta`, reads the rows of a query without a `SELECT`. `Meta` is the metadata the engine keeps of the row's version ([Meta fields](../../MqlReference/system-collections.md#meta-fields)):

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// dimensions is a product's [Dimensions].
type dimensions struct {
	Width  int32
	Height int32
	Depth  int32
}

// product is a row of [Shop].[Products].
type product struct {
	Sku        string
	Name       string
	Price      mnemic.Decimal
	Stock      int32
	Tags       []string `mnemic:"Tags,notnull"`
	Dimensions *dimensions
	Embedding  []float32
	Meta       mnemic.Meta
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	products, err := mnemic.QueryAs[product](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Price] >= @minimum
		ORDER BY [Sku]`,
		mnemic.Named("minimum", mnemic.DecimalFromInt64(1000)))
	if err != nil {
		log.Fatal(err)
	}
	for _, p := range products {
		fmt.Println(p.Sku, p.Name, "revision", p.Meta.Revision)
	}
}
```

It prints:

```text
CMP-1101 Mechanical keyboard revision <n>
ELE-2001 Aurora headphones revision <n>
```

`Meta` holds the version's `Revision`, `CreatedAt`, `CreatedBy`, `Sealed` and `SchemaVersion`, and a temporal collection's `ValidFrom` and `ValidTo` ([temporal collections](temporal.md)).

A field has the Go type its column decodes to, or a wider one that holds every value of it exactly ([values](values.md)). Where the column may be NULL, the field's type holds NULL: a pointer, which NULL leaves `nil`, a slice, a map or an interface. A tag names the column a field takes. Here `Who` takes `Name`, and `Email`, a pointer, holds the one NULL:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// contact is a customer's name, country and email address, which may be NULL.
type contact struct {
	Who     string `mnemic:"Name"`
	Country string
	Email   *string
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	contacts, err := mnemic.QueryAs[contact](ctx, shop, `
		FROM [Shop].[Customers]
		WHERE [Country] = 'SE'
		ORDER BY [Id]
		SELECT [Name], [Country], [Email]`)
	if err != nil {
		log.Fatal(err)
	}
	for _, c := range contacts {
		fmt.Println(c.Who, c.Country, c.Email == nil)
	}
}
```

It prints:

```text
Ada Lindqvist SE false
Chen Wei SE true
```

### Details

- Each column lands in the field whose `mnemic:"Name"` tag names it, or else the field whose name is the column's. Names compare exactly first, and then without regard to case as MQL compares names ([decoding rows into models](../conventions.md#decoding-rows-into-models)).
- `mnemic:"-"` leaves a field out.
- A comma at a tag's end ends the name, as `encoding/json` reads its tags. So `mnemic:"-,"` names the column `-`, and `mnemic:"x,notnull,"` names the column `x,notnull` rather than the column `x` refusing NULL.
- A slice, map or interface field whose tag ends in `,notnull`, such as `mnemic:"Tags,notnull"`, refuses NULL.
- An embedded struct without a tag lends the struct its fields.
- A struct whose two fields take one name, such as `Sku` and `SKU`, is refused before it decodes anything.

### A type that decodes itself

A type that decodes a value its own way implements one of two methods, on its pointer:

- `ScanMnemicValue(value any) error`, of `mnemic.ValueScanner`, decodes one value. `Scan`, `ScanStruct`, `QueryAs` and `CollectRows` call it for a column, or a field of a struct, of that type. It gets the value as `Row.Get` gives it, `nil` for NULL, and the scan fails with the error it returns. A struct that implements it is a value, never a document of fields.
- `ScanMnemicRow(row mnemic.Row) error`, of `mnemic.RowScanner`, decodes a whole row. `ScanStruct`, `QueryAs`, `CollectRows` and `RowsAs` hand it the row and decode nothing of it themselves.

So your program keeps its own representation of a value without a conversion step after every query:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// cents is a price in whole cents.
type cents int64

// ScanMnemicValue reads a DECIMAL price as cents, refusing NULL and a fraction of a cent.
func (c *cents) ScanMnemicValue(value any) error {
	price, ok := value.(mnemic.Decimal)
	if !ok {
		return fmt.Errorf("a price is a DECIMAL, not %T", value)
	}
	exact, err := price.Rescale(2)
	if err != nil {
		return err
	}
	unscaled := exact.Unscaled()
	if !unscaled.IsInt64() {
		return fmt.Errorf("the price %s does not fit in cents", price)
	}
	*c = cents(unscaled.Int64())
	return nil
}

// label is a product as one line of text, read from the columns it needs by name.
type label string

// ScanMnemicRow writes the product's name and its SKU.
func (l *label) ScanMnemicRow(row mnemic.Row) error {
	name, _ := row.Get("Name")
	sku, _ := row.Get("Sku")
	*l = label(fmt.Sprintf("%v (%v)", name, sku))
	return nil
}

type priced struct {
	Sku   string
	Price cents
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	const query = `
		FROM [Shop].[Products]
		WHERE [Price] >= 1000
		ORDER BY [Sku]`
	prices, err := mnemic.QueryAs[priced](ctx, shop, query+`
		SELECT [Sku], [Price]`)
	if err != nil {
		log.Fatal(err)
	}
	labels, err := mnemic.QueryAs[label](ctx, shop, query)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("%+v\n%q\n", prices, labels)
}
```

It prints:

```text
[{Sku:CMP-1101 Price:149000} {Sku:ELE-2001 Price:249000}]
["Mechanical keyboard (CMP-1101)" "Aurora headphones (ELE-2001)"]
```

## Nested objects and arrays

An `OBJECT` field is a struct of its own, or a pointer to one where it may be NULL, which a NULL object leaves `nil`. The object's fields find the struct's by name, as a row's columns do. An `ARRAY` is a slice of its elements: a slice of structs for an array of objects, and a slice of slices for an array of arrays. In `[Shop].[Products]`, the tags are a slice of strings whose tag refuses NULL, as the schema does, and the dimensions a pointer to a struct:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"strings"

	mnemic "mnemic.io/go"
)

// dimensions is a product's [Dimensions].
type dimensions struct {
	Width  int32
	Height int32
	Depth  int32
}

// shelf is a product's SKU, tags and dimensions.
type shelf struct {
	Sku        string
	Tags       []string `mnemic:"Tags,notnull"`
	Dimensions *dimensions
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	products, err := mnemic.QueryAs[shelf](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Sku] IN ('ELE-2001', 'CMP-1102', 'HOM-3002')
		ORDER BY [Sku]
		SELECT [Sku], [Tags], [Dimensions]`)
	if err != nil {
		log.Fatal(err)
	}
	for _, p := range products {
		size := "no dimensions"
		if d := p.Dimensions; d != nil {
			size = fmt.Sprintf("%d x %d x %d", d.Width, d.Height, d.Depth)
		}
		fmt.Printf("%s: [%s] %s\n", p.Sku, strings.Join(p.Tags, ", "), size)
	}
}
```

It prints:

```text
CMP-1102: [wireless, usb-c] no dimensions
ELE-2001: [wireless] 180 x 200 x 80
HOM-3002: [] no dimensions
```

- No array element is NULL, so an element type needs no pointer.
- An empty array fills an empty slice, which is not `nil`, so `HOM-3002`'s tags are `[]string{}`. Only a NULL array leaves a slice `nil`, which `,notnull` refuses.
- A named type ([composite types](../../MqlReference/composite-types.md)) is an object of the same fields wherever a field is declared with it, so its struct is written once and every such field names it.

[Nested documents](queries.md#nested-documents) writes objects and arrays, filters on an array's elements and edits an array in its document.

## Enums

A row carries an enum field's member as its value, an integer or a `GUID`, never its label ([enums](../../MqlReference/enums.md)). So an MQL enum is a Go type defined over its underlying type, such as `int32` for an `INT32` enum or `mnemic.UUID` for a `GUID` one. An integer enum has a constant for each member, and a `GUID` enum a variable, since Go has no constants of an array type.

`[Shop].[OrderStatus]` is an `INT32` enum, and `[Shop].[Orders]`'s `[Status]` holds one of its members. The type names its members' values, and its labels for `String`:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"time"

	mnemic "mnemic.io/go"
)

// orderStatus is [Shop].[OrderStatus]: a row carries a member's value, never its label.
type orderStatus int32

const (
	statusPlaced    orderStatus = 1
	statusPaid      orderStatus = 2
	statusShipped   orderStatus = 3
	statusDelivered orderStatus = 4
	statusCancelled orderStatus = 5
)

var statusLabels = map[orderStatus]string{
	statusPlaced:    "Placed",
	statusPaid:      "Paid",
	statusShipped:   "Shipped",
	statusDelivered: "Delivered",
	statusCancelled: "Cancelled",
}

// ScanMnemicValue reads a member's value, refusing one no member names.
func (s *orderStatus) ScanMnemicValue(value any) error {
	v, ok := value.(int32)
	if _, member := statusLabels[orderStatus(v)]; !ok || !member {
		return mnemic.UnknownEnumValue("[Shop].[OrderStatus]", value)
	}
	*s = orderStatus(v)
	return nil
}

// String is the member's label.
func (s orderStatus) String() string {
	return statusLabels[s]
}

type order struct {
	PlacedAt time.Time
	Status   orderStatus
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	orders, err := mnemic.QueryAs[order](ctx, shop, `
		FROM [Shop].[Orders]
		WHERE [CustomerId] = @customer AND [Status] <> @cancelled
		ORDER BY [PlacedAt]
		SELECT [PlacedAt], [Status]`,
		mnemic.NamedArgs{"customer": int32(1), "cancelled": statusCancelled})
	if err != nil {
		log.Fatal(err)
	}
	for _, o := range orders {
		fmt.Println(o.PlacedAt.Format(time.DateOnly), o.Status)
	}
}
```

It prints:

```text
2026-03-02 Delivered
2026-03-18 Paid
```

A member binds as a parameter as the type it is defined over, as `@cancelled` does, and reads back into the type as any value does. Its `ScanMnemicValue` ([a type that decodes itself](#a-type-that-decodes-itself)) accepts only the members' values. It returns `mnemic.UnknownEnumValue` for any other, as a generated enum type's does, so a row holding a value no member names is refused.

## Subtypes

A row of a collection with subtypes is of the subtype its `_type` names ([subtypes](../../MqlReference/polymorphism.md)). So in Go it is an interface that each subtype's struct implements, and a type switch tells them apart. `[Shop].[Payments]` holds payments by card and by invoice, and a payment of either subtype goes in with `SUBTYPE`.

Each subtype's struct embeds a struct of the columns every payment has, including `_type`, `Meta` and `Envelope`, because a row with a column no field takes is refused. The decoder that `mnemic.RegisterRowVariants` registers for the `Payment` interface scans each row into the struct its `_type` names. This program adds a card payment, reads every payment and deletes the one it added:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// Payment is a row of [Shop].[Payments]: a *CardPayment or an *InvoicePayment, by its _type.
type Payment interface {
	isPayment()
}

// PaymentBase holds the columns every payment has.
type PaymentBase struct {
	Type     string `mnemic:"_type"`
	ID       mnemic.UUID
	OrderID  mnemic.UUID
	Amount   mnemic.Decimal
	Meta     mnemic.Meta
	Envelope []byte
}

type CardPayment struct {
	PaymentBase
	Last4 string
}

type InvoicePayment struct {
	PaymentBase
	DueDays int32
}

func (*CardPayment) isPayment()    {}
func (*InvoicePayment) isPayment() {}

// decodePayment scans a row into the struct of the subtype its _type names.
func decodePayment(row mnemic.Row) (Payment, error) {
	name, err := mnemic.Discriminator(row.Object, "[Shop].[Payments]", "_type")
	if err != nil {
		return nil, err
	}
	switch {
	case mnemic.SameName(name, "card"):
		v := new(CardPayment)
		return v, mnemic.ScanStruct(row, v)
	case mnemic.SameName(name, "invoice"):
		v := new(InvoicePayment)
		return v, mnemic.ScanStruct(row, v)
	}
	return nil, mnemic.UnknownSubtype("[Shop].[Payments]", name)
}

func init() {
	mnemic.RegisterRowVariants(decodePayment)
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Payments] SUBTYPE [card] (
			[Id]: '30000000-0000-4000-8000-000000000004',
			[OrderId]: '10000000-0000-4000-8000-000000000004',
			[Amount]: 3980, [Last4]: '0005')`)
	if err != nil {
		log.Fatal(err)
	}

	payments, err := mnemic.QueryAs[Payment](ctx, shop, `
		FROM [Shop].[Payments]
		ORDER BY [Amount]`)
	if err != nil {
		log.Fatal(err)
	}
	for _, payment := range payments {
		switch p := payment.(type) {
		case *CardPayment:
			fmt.Println(p.Amount, "by card ending", p.Last4)
		case *InvoicePayment:
			fmt.Println(p.Amount, "due in", p.DueDays, "days")
		}
	}

	_, err = shop.Exec(ctx, `
		DELETE FROM [Shop].[Payments]
		WHERE [Id] = '30000000-0000-4000-8000-000000000004'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
690 by card ending 1881
1490 due in 30 days
3870 by card ending 4242
3980 by card ending 0005
```

A row holds the fields every subtype has as its columns, and those of its own subtype in `row.Extension()`, which `ScanStruct` reads after them. An interface decodes through the decoder you register for it:

- `mnemic.RegisterRowVariants` registers one for a collection's rows, and `mnemic.RegisterVariants` one for a polymorphic field's objects.
- The decoder reads the discriminator with `mnemic.Discriminator`, and compares it with each subtype's name by `mnemic.SameName`.
- It scans the row or the object into that subtype's struct with `ScanStruct` or `ScanObject`, and returns `mnemic.UnknownSubtype` for a name it does not know.

`Discriminator` reads the column of exactly the discriminator's name, or else the first whose name is the same as MQL compares names. It refuses a value whose discriminator is missing, NULL or no `STRING`, so a row is refused for its `_type` before anything else of it. [Code generation](codegen.md#subtypes) writes the same interface and structs from the catalog.

## When a row has another shape

A row of another shape is refused at the first place it differs, and the error names that place alone, every name before any value ([decoding rows into models](../conventions.md#decoding-rows-into-models)). The checks run in this order:

1. A polymorphic row's discriminator: missing, NULL, no `STRING`, or naming no subtype the decoder knows.
2. A column, in the row's order, that no field takes, or whose field an earlier column took, which keeps it.
3. The first field, in the struct's order, that no column fills.
4. A value, field by field in the struct's order: NULL in a field that cannot hold it, a value the field cannot hold, or an enum value no member names. A nested struct or a slice's elements are checked the same way before the next field.

So a struct of another shape never comes back half filled. `QueryAs` returns the error with the rows it read before it:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

type stock struct {
	SKU   string `mnemic:"Sku"`
	Count int32  `mnemic:"Stock"`
	Note  *string
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	for _, selected := range []string{
		"SELECT [Sku], [Stock]",
		"SELECT [Sku], [Stock], [Name] AS [Note], [Price]",
		"SELECT [Sku], [Price] AS [Stock], [Name] AS [Note]",
	} {
		_, err = mnemic.QueryAs[stock](ctx, shop, "FROM [Shop].[Products]\n"+selected)
		fmt.Println(err)
	}
}
```

It prints:

```text
mnemic: the field Note of main.stock receives no column
mnemic: the column "Price" has no field in main.stock
mnemic: column "Stock": a DECIMAL value cannot be scanned into a Go value of type int32
```

A struct is held to each row as it is decoded, never to the catalog. So a migration that changes a collection's shape makes its rows refuse a struct that does not describe them, at the first place they differ, rather than decode wrongly. A field the migration adds is a column no field takes in the rows of a query without a `SELECT`. A member it adds to an enum is a value the enum's type refuses, until the type gains the member.

## See also

- [Decoding rows into models](../conventions.md#decoding-rows-into-models) — the rules every client's row decoding follows
- [Subtypes](../../MqlReference/polymorphism.md) — collections whose documents are of several subtypes
- [Enums](../../MqlReference/enums.md) — fields that hold one of a list of members
- [Code generation](codegen.md) — the same types, generated from the catalog
