# Temporal collections

Read what a document was at any instant, keep every version of it, and schedule a change to take effect later.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

A temporal collection keeps every version of each document. A version is valid from one instant until the next version takes over, so the collection answers what a document was at any instant ([temporal queries](../../MqlReference/temporal.md)). `[Shop].[Prices]` is temporal: it holds each product's price over time.

## Read the past

A query reads the versions valid now, and `AS OF` the versions valid at the instant it names:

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

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	now, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
		FROM [Shop].[Prices]
		WHERE [Sku] = @sku
		SELECT [Price]`,
		mnemic.Named("sku", "ELE-2001"))
	if err != nil {
		log.Fatal(err)
	}
	february := time.Date(2026, 2, 1, 0, 0, 0, 0, time.UTC)
	then, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
		FROM [Shop].[Prices] AS OF @at
		WHERE [Sku] = @sku
		SELECT [Price]`,
		mnemic.NamedArgs{"at": february, "sku": "ELE-2001"})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("%s now, %s on %s\n", now[0], then[0], february.Format(time.DateOnly))
}
```

It prints:

```text
2490 now, 2690 on 2026-02-01
```

## List a document's versions

A row of a temporal collection carries the bounds of its version in its `Meta` column. `[Meta].[ValidFrom]` is the instant the version starts at, and `[Meta].[ValidTo]` the instant the next version takes over, NULL for a version with no end. `mnemic.Meta` holds them as its `ValidFrom` and `ValidTo`, `nil` there.

`IN BETWEEN` reads every version that overlaps a range, so the range from the first instant MQL writes to the last reads a document's whole history:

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

type version struct {
	Price mnemic.Decimal
	Meta  mnemic.Meta
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	versions, err := mnemic.QueryAs[version](ctx, shop, `
		FROM [Shop].[Prices]
			IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
		WHERE [Sku] = @sku
		ORDER BY [Meta].[ValidFrom]
		SELECT [Price], [Meta]`,
		mnemic.Named("sku", "CMP-1102"))
	if err != nil {
		log.Fatal(err)
	}
	for _, v := range versions {
		to := "open end"
		if v.Meta.ValidTo != nil {
			to = v.Meta.ValidTo.Format(time.DateOnly)
		}
		fmt.Printf("%s from %s to %s\n", v.Price, v.Meta.ValidFrom.Format(time.DateOnly), to)
	}
}
```

It prints:

```text
790 from 2026-01-01 to 2026-02-15
690 from 2026-02-15 to open end
```

A range between two instants lists the versions that overlap it, half-open: `IN BETWEEN @from AND @to` reads a version valid at any instant from `@from` up to, but not including, `@to`. A `SELECT` reads the bounds as columns of their own, such as `[Meta].[ValidFrom] AS [From]`.

## Write versions

A document inserted without an instant is valid from the moment it is written. `VALID FROM` gives the instant its first version starts at, which may lie in the past. `VALID FROM … TO …` writes a version over a range of its own, from one instant until another, in place of what the document held then. It leaves the versions before and after the range as they were ([INSERT](../../MqlReference/dml.md#insert)). Here the coffee set, which the [first program](README.md#a-first-program) added, gets a price from the start of 2026 and a sale in March. The program then ends the price ([end a document](#end-a-document)), so the prices valid now stay as the README made them:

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

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	first := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Prices] ([Sku]: @sku, [Price]: @price)
		VALID FROM @from`,
		mnemic.NamedArgs{"sku": "HOM-3001", "price": mnemic.DecimalFromInt64(540), "from": first})
	if err != nil {
		log.Fatal(err)
	}
	sale := time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC)
	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Prices] ([Sku]: @sku, [Price]: @price)
		VALID FROM @from TO @to`,
		mnemic.NamedArgs{
			"sku": "HOM-3001", "price": mnemic.DecimalFromInt64(490),
			"from": sale, "to": sale.AddDate(0, 1, 0),
		})
	if err != nil {
		log.Fatal(err)
	}

	for _, at := range []time.Time{sale.AddDate(0, 0, -1), sale, sale.AddDate(0, 1, 0)} {
		price, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
			FROM [Shop].[Prices] AS OF @at
			WHERE [Sku] = @sku
			SELECT [Price]`,
			mnemic.NamedArgs{"at": at, "sku": "HOM-3001"})
		if err != nil {
			log.Fatal(err)
		}
		fmt.Println(at.Format(time.DateOnly), price[0])
	}

	_, err = shop.Exec(ctx, `
		DELETE FROM [Shop].[Prices]
		WHERE [Sku] = 'HOM-3001'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
2026-02-28 540
2026-03-01 490
2026-04-01 540
```

Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there. A `time.Time` binds with its own offset, and one with a fraction finer than 100 nanoseconds is refused. So round or truncate an instant taken from the clock first ([dates and times](values.md#dates-and-times)).

## Schedule a change

<a id="scheduling-a-change"></a>
An update given `VALID FROM` takes effect at that instant instead. The version valid then ends at it, and the new one lasts as long as that one would have. `CANCEL VERSION AT` removes a version that has not taken effect yet, by the instant it starts at, and `UPDATE PREVIOUS VALID TO NULL` gives the version before it its open end again ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)). So this program leaves the prices as it found them, and prints the same each time it runs:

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

type price struct {
	Price mnemic.Decimal
	From  time.Time
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Prices]
		SET ([Price]: 2290)
		WHERE [Sku] = 'ELE-2001'
		VALID FROM DATEADD('MONTH', 1, NOW)`)
	if err != nil {
		log.Fatal(err)
	}

	const nextMonth = `
		FROM [Shop].[Prices] AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
		WHERE [Sku] = 'ELE-2001'
		SELECT [Price], [Meta].[ValidFrom] AS [From]`
	now, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
		FROM [Shop].[Prices]
		WHERE [Sku] = 'ELE-2001'
		SELECT [Price]`)
	if err != nil {
		log.Fatal(err)
	}
	then, err := mnemic.QueryAs[price](ctx, shop, nextMonth)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("%v now, %v next month\n", now[0], then[0].Price)

	_, err = shop.Exec(ctx, `
		CANCEL VERSION AT @at FROM [Shop].[Prices]
		WHERE [Sku] = 'ELE-2001'
		UPDATE PREVIOUS VALID TO NULL`,
		mnemic.NamedArgs{"at": then[0].From})
	if err != nil {
		log.Fatal(err)
	}
	kept, err := mnemic.QueryAs[price](ctx, shop, nextMonth)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("%v next month once cancelled\n", kept[0].Price)
}
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way.

## End a document

<a id="ending-a-document"></a>

A `DELETE` ends the document's current version at the moment it runs and keeps its history, so a read at an earlier instant still finds it:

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

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	_, err = shop.Exec(ctx, "INSERT INTO [Shop].[Prices] ([Sku]: 'OUT-4002', [Price]: 320)")
	if err != nil {
		log.Fatal(err)
	}
	starts, err := mnemic.QueryAs[time.Time](ctx, shop, `
		FROM [Shop].[Prices]
		WHERE [Sku] = 'OUT-4002'
		SELECT [Meta].[ValidFrom] AS [From]`)
	if err != nil {
		log.Fatal(err)
	}
	_, err = shop.Exec(ctx, `
		DELETE FROM [Shop].[Prices]
		WHERE [Sku] = 'OUT-4002'`)
	if err != nil {
		log.Fatal(err)
	}

	gone, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
		FROM [Shop].[Prices]
		WHERE [Sku] = 'OUT-4002'
		SELECT [Price]`)
	if err != nil {
		log.Fatal(err)
	}
	kept, err := mnemic.QueryAs[mnemic.Decimal](ctx, shop, `
		FROM [Shop].[Prices] AS OF @at
		WHERE [Sku] = 'OUT-4002'
		SELECT [Price]`,
		mnemic.Named("at", starts[0]))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(len(gone) == 0, kept[0])
}
```

It prints:

```text
true 320
```

`DELETE … AT` ends it at another instant, and a version scheduled after the end is cancelled with it ([DELETE](../../MqlReference/dml.md#delete)).

## See also

- [Temporal queries](../../MqlReference/temporal.md) — `AS OF`, `IN BETWEEN` and versions in MQL
- [Meta fields](../../MqlReference/system-collections.md#meta-fields) — a version's bounds and revision
- [Values](values.md#dates-and-times) — how a `time.Time` binds
