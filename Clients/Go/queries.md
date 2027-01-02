# Queries

Run MQL statements, give them values as parameters, and read their rows into structs or variables of your own.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read rows into a struct

`QueryAs` runs a statement and reads every row into a struct of your own, whose fields are the columns the `SELECT` names:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

type customer struct {
	Name    string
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

	customers, err := mnemic.QueryAs[customer](ctx, shop, `
		FROM [Shop].[Customers]
		ORDER BY [Name]
		SELECT [Name], [Country], [Email]`)
	if err != nil {
		log.Fatal(err)
	}
	for _, c := range customers {
		email := "no email"
		if c.Email != nil {
			email = *c.Email
		}
		fmt.Printf("%s (%s): %s\n", c.Name, c.Country, email)
	}
}
```

It prints:

```text
Ada Lindqvist (SE): ada@example.com
Bruno Costa (PT): bruno@example.com
Chen Wei (SE): no email
```

`Email` is a pointer because the column may be NULL, which leaves it `nil`. A query without a `SELECT` returns every field of the collection and, after them, `Meta`, the metadata of the row's version: a struct that reads such rows has a field for each, as [a collection's type](types.md#a-collections-type) shows. A struct is held to every row's shape, and [when a row has another shape](types.md#when-a-row-has-another-shape) says what a row that differs fails with.

## Scan rows into variables

`Query` runs a statement and streams its rows as the server sends them. `Next` reads the next row, `Scan` copies its columns, in order, into the variables it points at, and `Err` is the failure that ended the rows, if one did:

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
		FROM [Shop].[Products]
		WHERE [Price] >= @minimum
		ORDER BY [Price] DESC
		SELECT [Sku], [Price]`,
		mnemic.Named("minimum", mnemic.DecimalFromInt64(1000)))
	if err != nil {
		log.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var sku string
		var price mnemic.Decimal
		if err := rows.Scan(&sku, &price); err != nil {
			log.Fatal(err)
		}
		fmt.Println(sku, price)
	}
	if err := rows.Err(); err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
ELE-2001 2490
CMP-1101 1490
```

`All()` is the same as an iterator of each `mnemic.Row` and the error that ended the rows. A row's `Get("Sku")` reads the column of exactly that name, and no other, and `Value(0)` reads the first:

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
		WHERE [Country] = 'SE'
		ORDER BY [Id]
		SELECT [Id], [Since]`)
	if err != nil {
		log.Fatal(err)
	}
	for customer, err := range rows.All() {
		if err != nil {
			log.Fatal(err)
		}
		since, _ := customer.Get("Since")
		fmt.Println(customer.Value(0), since, customer.Names())
	}
}
```

It prints:

```text
1 2024-03-14 [Id Since]
3 2025-06-30 [Id Since]
```

Rows are read once, to their end or until they are closed, by one goroutine. Rows that nobody reads keep their connection from reading the answers behind them. So read them to the end or close them, with `defer rows.Close()` where a loop may leave early. `Schema()` describes the result's columns and `Columns()` names them.

## Run a statement

`Exec` runs a statement and returns how it ended, a `mnemic.Result`:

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

	updated, err := shop.Exec(ctx, `
		UPDATE [Shop].[Customers]
		SET ([Email]: @email)
		WHERE [Id] = @id`,
		mnemic.NamedArgs{"email": "bruno@example.com", "id": int32(2)})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(updated.RowsAffected)
}
```

It prints:

```text
1
```

- `RowsAffected` is the number of documents a write changed, or -1 for a statement that counts none, such as `BEGIN TRANSACTION`, whose `TxID` names the transaction.
- `HasRows` is set for a statement that answered with rows, which `Exec` counts in `Rows` and drops. `StatementOutcome` is set when those rows are a write's `RETURNING`.
- `Query` returns the same `Result` from `Result()` once the rows ran out.

## Values travel as parameters

A value reaches a statement only as a parameter, so no value can change what the statement means. The text names each parameter with `@`, and `mnemic.Named(name, value)` or a `mnemic.NamedArgs` map gives the values by name, without the `@`:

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

	expensive, err := mnemic.QueryAs[string](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Price] >= @minimum
		ORDER BY [Sku]
		SELECT [Sku]`,
		mnemic.Named("minimum", mnemic.DecimalFromInt64(1000)))
	if err != nil {
		log.Fatal(err)
	}
	customers, err := mnemic.QueryAs[string](ctx, shop, `
		FROM [Shop].[Customers]
		WHERE [Id] BETWEEN @low AND @high
		ORDER BY [Id]
		SELECT [Name]`,
		mnemic.NamedArgs{"low": 2, "high": 3})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(expensive, customers)
}
```

It prints:

```text
[CMP-1101 ELE-2001] [Bruno Costa Chen Wei]
```

A result of one column reads into a slice of that column's type, as `QueryAs[string]` does here. A value passed without a name is refused, since MQL names every parameter. A parameter's MQL type follows the Go type of its value, never the value itself: an `int` binds as an `INT64`, an `int32` as an `INT32` and a `mnemic.Decimal` as a `DECIMAL` ([binding values](values.md#binding-values)).

## Building a statement

A `mnemic.Builder` writes a statement from parts. `Text` appends MQL as written, `Name` appends a bracketed name and `Value` appends a parameter. `Build` names the parameters `@p1`, `@p2` and so on, and returns the text and the arguments for `Query` or `Exec`:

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

	country := new(mnemic.Builder).Name("Country").Text(" = ").Value("SE")
	later := new(mnemic.Builder).Name("Id").Text(" > ").Value(int32(1))
	text, args, err := new(mnemic.Builder).
		Text("FROM ").Name("Shop", "Customers").
		Text(" WHERE ").Append(country).Text(" AND ").Append(later).
		Text(" ORDER BY [Id]").
		Text(" SELECT [Name]").
		Build()
	if err != nil {
		log.Fatal(err)
	}
	names, err := mnemic.QueryAs[string](ctx, shop, text, args...)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(text)
	fmt.Println(names)
}
```

It prints:

```text
FROM [Shop].[Customers] WHERE [Country] = @p1 AND [Id] > @p2 ORDER BY [Id] SELECT [Name]
[Chen Wei]
```

`Build` reads the text as MQL's lexer does, each `[` opening a name, an element marker or an array literal as [square brackets](../../MqlReference/syntax.md#square-brackets-names-and-arrays) decide. It places a value wherever a parameter can stand, including inside an array literal and after an array edit's `APPEND [`, `INSERT [` and `REPLACE [`.

### Details

- A value inside a quoted string, a bracketed name or a comment is refused, since no parameter can stand there.
- A value touching a name is refused too: `Text("WHERE [Name] = '").Value(name).Text("'")` is an error rather than a quoted value. Write `Text("WHERE [Name] = ").Value(name)`.
- A name that holds `'` or a doubled `]` hides no value after it.
- A builder appended to another keeps its values as parameters.
- The numbering skips every `@pN` the text already uses, so a builder's values combine with named parameters of your own, including `@p2`.

## Names

The name of a collection or a field is no value and cannot be a parameter. `Name` writes one as text, each part in brackets and the parts joined by dots, and `mnemic.QuoteName` brackets one part. A name is written as MQL reads it between brackets ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)): every character stands for itself, and each `]` is doubled. So `O'Brien` is `[O'Brien]` and `a]b` is `[a]]b]`.

### Details

- Spaces, punctuation, `'`, `[` and letters of any script stand for themselves in a name.
- Only a name MQL reads as none is refused: an empty one, one of white space alone, one holding NUL and one that is not UTF-8.
- `Build` places a name only where MQL reads one. After a `:`, where a `[` that begins a value opens an array, a name such as `1st` is written in parentheses, `[Copy]: ([1st])`, the same field.
- A name inside a string or a comment, or where MQL reads an array, is an error.
- Text you build from your own names with `+` is sent as written.

## Integers

A Go integer binds as the MQL integer of its size, `int` and `int64` as `INT64`. An unsigned integer binds as the smallest signed type that holds every value of it, and a `uint` or `uint64` as a `DECIMAL` of scale 0. A defined type binds as the type it is defined over, so an enum declared `type Status int32` binds as `INT32`:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

type sums struct {
	Big   int64
	Small int16
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	rows, err := mnemic.QueryAs[sums](ctx, shop, `
		FROM SERIES 1 TO 2 [s]
		SELECT @big + 1 AS [Big], @small AS [Small]`,
		mnemic.NamedArgs{"big": int64(1) << 62, "small": int16(7)})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("%+v\n", rows)
}
```

It prints:

```text
[{Big:4611686018427387905 Small:7}]
```

## Streaming rows

A query's rows arrive as the server sends them. Rows wait in a buffer of `Config.RowBufferBytes`, 4 MiB by default, and a full buffer stops the connection reading, so the server waits for a slow reader instead of your program's memory filling. Leaving the loop of `All()` before the rows end, by `break` or `return`, cancels the rest of the statement, and so does `Close`:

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

	steps, err := shop.Query(ctx, `
		FROM SERIES 0 TO 1000000 [s]
		SELECT [Value]`)
	if err != nil {
		log.Fatal(err)
	}
	for step, err := range steps.All() {
		if err != nil {
			log.Fatal(err)
		}
		if value, _ := step.Get("Value"); value == int64(3) {
			break
		}
	}
	fmt.Println("stopped early")
}
```

It prints:

```text
stopped early
```

An error that ends a query is returned at the next read of the rows. The rows read before it stay delivered, and are not a whole result.

## Nested documents

A field can hold an object of fields of its own, and an array of values. In `[Shop].[Products]`, `[Tags]` is an array of strings and `[Dimensions]` an object that may be NULL. A document literal writes an object as its fields in parentheses and an array as its elements in square brackets, and each value inside them may be a parameter ([document literals](../../MqlReference/document-literals.md)):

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

	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Products] (
			[Sku]: @sku, [Name]: @name, [Price]: @price, [Stock]: @stock,
			[Tags]: [@first, @second],
			[Dimensions]: ([Width]: @width, [Height]: @height, [Depth]: @depth))`,
		mnemic.NamedArgs{
			"sku": "HOM-3003", "name": "Bamboo cutting board",
			"price": mnemic.DecimalFromInt64(390), "stock": 20,
			"first": "kitchen", "second": "bamboo",
			"width": int32(400), "height": int32(20), "depth": int32(250),
		})
	if err != nil {
		log.Fatal(err)
	}

	products, err := shop.Query(ctx, `
		FROM [Shop].[Products]
		WHERE [Sku] IN ('ELE-2001', 'HOM-3002', 'HOM-3003')
		ORDER BY [Sku]
		SELECT [Sku], [Tags], [Dimensions]`)
	if err != nil {
		log.Fatal(err)
	}
	for product, err := range products.All() {
		if err != nil {
			log.Fatal(err)
		}
		sku, _ := product.Get("Sku")
		tags, _ := product.Get("Tags")
		dimensions, _ := product.Get("Dimensions")
		fmt.Println(sku, tags, dimensions)
	}

	_, err = shop.Exec(ctx, `
		DELETE FROM [Shop].[Products]
		WHERE [Sku] = 'HOM-3003'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
ELE-2001 [wireless] {Width=180, Height=200, Depth=80}
HOM-3002 [] <nil>
HOM-3003 [kitchen bamboo] {Width=400, Height=20, Depth=250}
```

A row holds an `OBJECT` as a `mnemic.Object` of its fields in their order, `nil` where the object is NULL, and an `ARRAY` as a `[]any` of its elements ([values](values.md)). A struct of your own reads them into a struct and a slice ([nested objects and arrays](types.md#nested-objects-and-arrays)). A Go struct or map, and a slice other than `[]byte` and `[]float32`, is no parameter and is refused ([binding values](values.md#binding-values)). The program deletes the board at its end, so the sample stays as the README made it and the program runs again.

A path of names reads a field inside an object, such as `[Dimensions].[Width]`, which is NULL where the object is. Selected with `AS`, it is a column of its own. `[]` after an array's name tests its elements, so `[Tags][] = @tag` matches a product any of whose tags is the parameter's ([array queries](../../MqlReference/arrays.md)):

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

	wireless, err := shop.Query(ctx, `
		FROM [Shop].[Products]
		WHERE [Tags][] = @tag
		ORDER BY [Sku]
		SELECT [Sku], [Dimensions].[Width] AS [Width]`,
		mnemic.Named("tag", "wireless"))
	if err != nil {
		log.Fatal(err)
	}
	for product, err := range wireless.All() {
		if err != nil {
			log.Fatal(err)
		}
		sku, _ := product.Get("Sku")
		width, _ := product.Get("Width")
		if width == nil {
			fmt.Println(sku, "has no dimensions")
			continue
		}
		fmt.Println(sku, "is", width, "wide")
	}
}
```

It prints:

```text
CMP-1102 has no dimensions
ELE-2001 is 180 wide
```

`ALTER` in an `UPDATE`'s `SET` edits an array in its document, element by element in the order its edits are written, without sending the whole array back ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). Here `DELETE … WHERE` removes every element its condition matches, the element named by its alias, and `APPEND` adds a tag at the end. The program then edits the mouse's tags back, so it runs again:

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

	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET (ALTER [Tags] (
			DELETE AS [tag] WHERE [tag] = @remove OR [tag] = @add,
			APPEND [@add]))
		WHERE [Sku] = @sku`,
		mnemic.NamedArgs{"add": "gift", "remove": "usb-c", "sku": "CMP-1102"})
	if err != nil {
		log.Fatal(err)
	}
	tags, err := mnemic.QueryAs[[]string](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Sku] = @sku
		SELECT [Tags]`,
		mnemic.Named("sku", "CMP-1102"))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("%q\n", tags[0])

	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET (ALTER [Tags] (
			DELETE AS [tag] WHERE [tag] = @add,
			APPEND [@remove]))
		WHERE [Sku] = @sku`,
		mnemic.NamedArgs{"add": "gift", "remove": "usb-c", "sku": "CMP-1102"})
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
["wireless" "gift"]
```

To build an object or an array from values of your own, write each of them as a parameter inside the literal, as the `Builder` places them ([building a statement](#building-a-statement)).

## Request options

Beside a statement, a request can ask for the total number of rows, a page of them and their [read sources](#read-sources). Pass a `mnemic.RequestOptions` among the statement's arguments ([request options](../../MqlReference/connecting.md#request-options)). None of these changes what the statement computes:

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

	page, err := shop.Query(ctx, `
		FROM [Shop].[Customers]
		ORDER BY [Id]
		SELECT [Name]`,
		mnemic.RequestOptions{IncludeTotalCount: true, Page: &mnemic.Page{Offset: 0, Limit: 2}})
	if err != nil {
		log.Fatal(err)
	}
	names, err := mnemic.CollectRows[string](page)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(names, page.Result().TotalCount)
}
```

It prints:

```text
[Ada Lindqvist Bruno Costa] 3
```

`TotalCount` is there once the rows ran out.

Two more fields concern the statement's commit ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). `ReportCommitOutcome` asks a failure to say whether it left a commit in doubt. `TxID` names the transaction a statement outside a transaction commits in. Servers of the 1.0 releases refuse both with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request).

## Read sources

A query asked for its read sources reports, once for its whole result, the reads it made and which of them each column's values came from ([read sources](../../MqlReference/read-sources.md)). `mnemic.RequestOptions{ReadSources: true}` asks for them. They arrive in the result's schema, `rows.Schema().ReadSources`, a `*protocol.ReadSources` that is `nil` when the request did not ask:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
	"mnemic.io/go/protocol"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	rows, err := shop.Query(ctx, `
		FROM [Shop].[Products]
		WHERE [Sku] = 'ELE-2001'
		SELECT [Sku], [Price]`,
		mnemic.RequestOptions{ReadSources: true})
	if err != nil {
		log.Fatal(err)
	}
	columns, sources := rows.Columns(), rows.Schema().ReadSources
	for row, err := range rows.All() {
		if err != nil {
			log.Fatal(err)
		}
		fmt.Println(row.Values())
	}
	for _, entry := range sources.Entries {
		read := sources.Reads[entry.Reads[0]]
		collection, err := mnemic.QueryAs[string](ctx, shop, `
			FROM [Mnemic].[Collections]
			WHERE [CollectionId] = @id
			SELECT [Name]`,
			mnemic.Named("id", read.CollectionID))
		if err != nil {
			log.Fatal(err)
		}
		current := read.Mode == protocol.ReadCurrent
		fmt.Println(columns[entry.Path[0]], "from", collection, "computed:", entry.Computed,
			"current:", current)
	}
}
```

It prints:

```text
[ELE-2001 2490]
Sku from [[Shop].[Products]] computed: false current: true
Price from [[Shop].[Products]] computed: false current: true
```

A read source names the stored collection a read came from and how it chose its versions: current, at one instant or over a range. It also says where each read's `[Meta].[ValidFrom]` and `[Meta].[ValidTo]` lie in the rows.

### Details

- `Reads` are the reads. Each has its `Mode`: `protocol.ReadCurrent`, `ReadAsOf`, `ReadRange`, `ReadLastPer`, `ReadPerRow` or `ReadUnknown`.
- A read's `At` is the instant of an `AS OF` read, and `From` and `To` the range of an `IN BETWEEN` one, in ticks of 100 nanoseconds since 0001-01-01 UTC.
- A read's `CollectionID` is the one `[Mnemic].[Collections]` lists as `CollectionId`, and `0` for a system collection or a series. Its `ValidFrom` and `ValidTo` are the paths of its version bounds in the rows.
- `Entries` are the places in the rows. Each holds a `Path` of ordinals through the schema's fields, the first a column's, and the indexes of its `Reads`. `Computed` says whether its values were computed from several rows rather than passed unchanged from one.
- A statement that reads no rows, such as a write, is refused with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported) when it asks for them.

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. The `Config`'s `StatementAnswered` receives each answer, the values among them:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.StatementAnswered = func(answer mnemic.StatementAnswer) {
		outcome := "failed"
		if answer.Succeeded {
			outcome = "succeeded"
		}
		fmt.Printf("%s: %s, %d values\n", answer.MQL, outcome, len(answer.Annotations))
	}

	ctx := context.Background()
	shop, err := mnemic.ConnectConfig(ctx, cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	if _, err := shop.Exec(ctx, "FROM [Shop].[Products]"); err != nil {
		log.Fatal(err)
	}
	_, err = shop.Exec(ctx, "FROM [Shop].[Missing]")
	var missing *mnemic.Error
	if !errors.As(err, &missing) {
		log.Fatal(err)
	}
	fmt.Println(missing.Code)
}
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `Annotations` maps each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to an `int64`, a `bool` or a `string`.

### Details

- `StatementAnswered` is called once for every statement whose answer arrived, the ones a transaction, a batch and a subscription send for you among them. A statement whose connection ended before its answer is not reported.
- It is called before the call that sent the statement returns, or before its rows end. `Succeeded` is false for an error the server answered.
- The connection reads nothing until it returns, so it returns quickly and never waits on the connection. A panic in it is recovered, and the answer goes on to its caller. A call whose context ends stops waiting for it and returns the answer that arrived.
- A `PoolConfig`'s embedded `Config` gives it to every connection of its pool, which call it side by side.
- The client asks for the values when it connects ([features](../../Protocol/connection.md#features)). A server that sets none, or that predates them, answers with none, and `Annotations` is empty.

## See also

- [Queries](../../MqlReference/queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT` in MQL
- [Parameters](../../MqlReference/parameters.md) — what a parameter can stand for
- [Your own types](types.md) — rows into structs of your own
- [Values](values.md) — the Go type of each MQL value
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) — the frame that carries the values, and [statement answers](../conventions.md#statement-answers), the rule every client follows
