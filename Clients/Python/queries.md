# Queries

Read rows with `query`, each holding its columns and, without a `SELECT`, the row's `Meta`, and run any other statement with `execute`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read rows and run a statement

`query` streams a statement's rows, and `execute` runs a statement and returns how it ended:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Price] > 500
        ORDER BY [Price] DESC
        SELECT [Sku], [Price]
        """
    )
    for product in rows:
        print(product["Sku"], product["Price"])

    restocked = shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: 6)
        WHERE [Sku] = 'HOM-3002'
        """
    )
    print(restocked.kind.name, restocked.affected_count)
    # Put the mug set's stock back.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: 0)
        WHERE [Sku] = 'HOM-3002'
        """
    )
```

It prints:

```text
ELE-2001 2490
CMP-1101 1490
CMP-1102 690
HOM-3001 540
AFFECTED 1
```

A `Row` holds the statement's columns in their order, with exact values ([values](values.md)):

- `row[0]` and `row["Sku"]` read one column. A name finds the column of exactly that name, as a mapping finds its key.
- `len(row)` counts the columns, and `keys()`, `items()` and `as_dict()` read them all.

`execute` returns an `Outcome`, whose `kind` says how the statement ended:

| `kind` | When | What the outcome holds |
|---|---|---|
| `OutcomeKind.AFFECTED` | A write | `affected_count`, the documents it changed |
| `OutcomeKind.DONE` | A statement without a count, such as `BEGIN TRANSACTION` | `tx_id`, which names a transaction it began |
| `OutcomeKind.ROWS` | A statement that answered with rows | `row_count`, the rows `execute` counted and dropped |

## A row's Meta

A row read without a `SELECT` holds every field of its collection, then `Meta`, the engine-managed metadata of the row's version, such as its `Revision` and `CreatedAt` ([Meta fields](../../MqlReference/system-collections.md#meta-fields)):

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    (customer,) = shop.query(
        """
        FROM [Shop].[Customers]
        WHERE [Id] = 3
        """
    )
    print(customer.keys())
    print(customer["Name"], customer["Email"], customer["Meta"]["Revision"])
```

It prints:

```text
('Id', 'Name', 'Email', 'Country', 'Since', 'Meta')
Chen Wei None 1
```

`Meta` is a `dict` of the version's metadata. A type of your own decodes it as `mnemic.models.Meta` ([a collection's type](types.md#a-collections-type)).

## Values travel as parameters

A value reaches a statement only as a parameter, so no value can change what the statement means. The text names each parameter with `@`, and a mapping gives the values by name, without the `@`:

```python
import os
from decimal import Decimal

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Price] >= @minimum
        ORDER BY [Sku]
        SELECT [Sku]
        """,
        {"minimum": Decimal(1000)},
    )
    print([product["Sku"] for product in rows])
```

It prints:

```text
['CMP-1101', 'ELE-2001']
```

On Python 3.14 and later, a t-string is the other form. Each `{…}` becomes a separate parameter, and its value travels beside the text:

```python
import os
from decimal import Decimal

import mnemic

minimum = Decimal(1000)
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        t"""
        FROM [Shop].[Products]
        WHERE [Price] >= {minimum}
        ORDER BY [Sku]
        SELECT [Sku]
        """
    )
    print([product["Sku"] for product in rows])
```

It prints:

```text
['CMP-1101', 'ELE-2001']
```

A t-string interpolated into another is joined to it, its values still parameters:

```python
import os
from decimal import Decimal

import mnemic

in_stock = t"[Stock] > {0}"
cheap = t"[Price] < {Decimal(1000)}"
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        t"""
        FROM [Shop].[Products]
        WHERE {in_stock} AND {cheap}
        ORDER BY [Sku]
        SELECT [Sku]
        """
    )
    print([product["Sku"] for product in rows])
```

It prints:

```text
['CMP-1102', 'HOM-3001']
```

The name of a collection or a field is no value and cannot be a parameter. Text you build from your own names is sent as written.

### Details

- Each `{…}` becomes `@p1`, `@p2` and so on in the text, numbered from 1 in the order the values appear.
- The numbering skips every `@pN` the t-string's own text already uses as a parameter, outside its strings, comments and names. So `'@p1'` in a string takes no number.
- A t-string also takes a mapping of your own named parameters, which its text names as `@name`. The numbering skips those names too, so `t"WHERE [Owner] = @p1 AND [Price] < {limit}"` with `{"p1": owner}` sends `@p2` for `limit`.
- The client refuses, with `ValueError`, a `{…}` inside a quoted string, a bracketed name or a comment, where no parameter can stand, and one that touches a name. `WHERE [Name] = '{name}'` is an error rather than a quoted value, and `WHERE [Name] = {name}` is the way to write it.
- A `{…}` takes no conversion or format spec.
- The client reads the t-string's text as MQL does, each `{…}` standing in it as the parameter it becomes.
- A bracketed name holds every character as written up to the first `]` that no other `]` follows, including `'` and `[`, and `]]` inside it is one `]` of the name ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)). So `[O'Brien]` and `[a]]b]` hide no `{…}` after them, and a `{…}` anywhere inside a name is refused.
- A `[` opens a name, the element marker `[]` or an array literal, as [square brackets](../../MqlReference/syntax.md#square-brackets-names-and-arrays) decide. An array's elements are values, so a `{…}` may stand in one: `SET ([Tags]: [{first}, {second}])` and `ALTER [Tags] (APPEND [{tag}], INSERT [{tag}] AT 0)` send each value as a parameter.
- After `:`, a `[` followed by a value's start, such as a digit, opens an array, so write a field copy from `[1st]` as `([1st])`.

## Integers

An `int` binds as an `INT64`, whatever its value, and one beyond the `INT64` range as a `DECIMAL` of scale 0 when one holds it ([binding values](values.md#binding-values)). `mnemic.Typed` names the type where the Python type does not say it:

```python
import os

import mnemic
from mnemic import MqlType, Typed

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    (row,) = shop.query(
        """
        FROM SERIES 1 TO 2 [s]
        SELECT @big + 1 AS [Big], @small AS [Small]
        """,
        {"big": 2**62, "small": Typed(MqlType.INT16, 7)},
    )
    print(row["Big"], row["Small"], row.keys())
```

It prints:

```text
4611686018427387905 7 ('Big', 'Small')
```

`Typed` takes `INT8`, `INT16`, `INT32`, `INT64`, `FLOAT32`, `FLOAT64` and the other scalar types. It refuses a value its type cannot hold exactly, such as a `float` that is no `FLOAT32`, with `ValueError`.

## Streaming rows

A query's rows arrive as the server sends them. Leaving a `with` block before the rows end, by `break` or an exception, cancels the rest of the statement:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    with shop.query(
        """
        FROM SERIES 0 TO 1000000 [s]
        SELECT [Value]
        """
    ) as steps:
        for step in steps:
            if step["Value"] == 3:
                break
    print(f"Stopped at {step['Value']}")
```

It prints:

```text
Stopped at 3
```

- A `Connection` reads the rows from the socket as the loop asks for them, so the server waits for a slow reader.
- An `AsyncConnection` stops reading the socket while 4,096 rows wait unread, and starts again once the loop has taken all but 1,024 of them.
- A result is read once, to its end or until it is closed, and `close()` does what leaving the block does. A result that nobody reads keeps its connection from reading the answers behind it.
- `schema` describes the result's columns and `columns` names them. `outcome` says how the answer ended once the rows ran out.
- An error that ends a query is raised where the rows are read, and the rows before it are not a result.

## Typed rows

A row's values are typed `Any`, since only the result's schema says what they are. Read rows into types of your own, which hold every row to their shape ([your own types](types.md)).

## Nested documents

A field can hold an object, which holds fields, or an array of values, and a statement writes and reads them as it does any other field. The sample database's products carry their tags in an array and, where they are known, their dimensions in an object.

A document literal writes an object as its fields in parentheses and an array as its elements in square brackets, and each value inside them may be a parameter ([document literals](../../MqlReference/document-literals.md)). A row holds an object as a `dict` of its fields, an array as a `list` of its elements and a `NULL` object as `None`. This program gives the keyboard its tags and dimensions, then reads them beside the mug set's, which has neither:

```python
import os

import mnemic

size = {"width": 440, "height": 40, "depth": 135}
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Tags]: ['usb-c', @tag],
             [Dimensions]: ([Width]: @width, [Height]: @height, [Depth]: @depth))
        WHERE [Sku] = @sku
        """,
        {"sku": "CMP-1101", "tag": "backlit", **size},
    )
    rows = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] IN ('CMP-1101', 'HOM-3002')
        ORDER BY [Sku]
        SELECT [Sku], [Tags], [Dimensions]
        """
    )
    for product in rows:
        print(product["Sku"], product["Tags"], product["Dimensions"])
    # Put the keyboard back as the README made it.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Tags]: ['usb-c'], [Dimensions]: NULL)
        WHERE [Sku] = 'CMP-1101'
        """
    )
```

It prints:

```text
CMP-1101 ['usb-c', 'backlit'] {'Width': 440, 'Height': 40, 'Depth': 135}
HOM-3002 [] None
```

A `dict` or a `list` is no parameter and is refused ([binding values](values.md#binding-values)). On Python 3.14, a t-string writes the same, `t"… [Tags]: ['usb-c', {tag}] …"` sending each value as a parameter ([values travel as parameters](#values-travel-as-parameters)).

A path of names reads a field inside an object, such as `[Dimensions].[Width]`, which is `None` where the object is `NULL`. Selected with `AS` it is a column of its own, and selected without `AS` the row holds the whole object it is in. `[]` after an array's name tests its elements, so `[Tags][] = 'wireless'` matches a product with any tag `wireless` ([array queries](../../MqlReference/arrays.md)):

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    wireless = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Tags][] = @tag
        ORDER BY [Sku]
        SELECT [Sku], [Dimensions].[Width] AS [Width]
        """,
        {"tag": "wireless"},
    )
    print([product.as_dict() for product in wireless])
```

It prints:

```text
[{'Sku': 'CMP-1102', 'Width': None}, {'Sku': 'ELE-2001', 'Width': 180}]
```

`ALTER` edits an array in its document, element by element in the order its edits are written, without sending the whole array back ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). This one deletes a tag and appends it again, and the program deletes it at its end, so it runs twice with the same result:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET (ALTER [Tags] (DELETE AS [tag] WHERE [tag] = @tag, APPEND [@tag]))
        WHERE [Sku] = @sku
        """,
        {"tag": "ergonomic", "sku": "CMP-1102"},
    )
    (mouse,) = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] = 'CMP-1102'
        SELECT [Tags]
        """
    )
    print(mouse["Tags"])
    # Delete the tag again, so the sample stays as the README made it.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET (ALTER [Tags] (DELETE AS [tag] WHERE [tag] = @tag))
        WHERE [Sku] = 'CMP-1102'
        """,
        {"tag": "ergonomic"},
    )
```

It prints:

```text
['wireless', 'usb-c', 'ergonomic']
```

A type of your own decodes an object as another type you write and an array as a tuple ([nested objects and arrays](types.md#nested-objects-and-arrays)).

## Request options

Beside a statement, a request can ask for the total number of rows, a page of them and their read sources ([request options](../../MqlReference/connecting.md#request-options)). None of these changes what the statement computes:

```python
import os

import mnemic

options = mnemic.RequestOptions(include_total_count=True, page_offset=0, page_limit=2)
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    query = """
        FROM [Shop].[Customers]
        ORDER BY [Id]
        SELECT [Name]
    """
    with shop.query(query, options=options) as page:
        print([customer["Name"] for customer in page], "of", page.total_count)
```

It prints:

```text
['Ada Lindqvist', 'Bruno Costa'] of 3
```

`total_count` is there once the rows ran out.

## Read sources

`RequestOptions(read_sources=True)` asks a query for its [read sources](../../MqlReference/read-sources.md): which read each column's values came from, and how that read chose its versions. They arrive once for the whole result, as `rows.schema.read_sources`, a `mnemic.protocol.ReadSources`, and never as a column of a row:

```python
import os

import mnemic

options = mnemic.RequestOptions(read_sources=True)
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    query = """
        FROM [Shop].[Products]
        WHERE [Sku] = @sku
        SELECT [Sku], [Price] * 2 AS [Double]
    """
    with shop.query(query, {"sku": "ELE-2001"}, options=options) as rows:
        assert rows.schema is not None
        sources = rows.schema.read_sources
        print([row.as_dict() for row in rows])

assert sources is not None
for read in sources.reads:
    print(read.mode.name, read.valid_from, read.valid_to)
for entry in sources.entries:
    print(rows.columns[entry.path[0]], entry.kind.name, entry.reads)
```

It prints:

```text
[{'Sku': 'ELE-2001', 'Double': Decimal('4980')}]
CURRENT () ()
Sku ROW (0,)
Double COMPUTED (0,)
```

- `reads` lists each read: its `mode`, a `ReadMode` such as `CURRENT`, `AS_OF` or `RANGE`, the instants it resolved as ticks (`at_ticks`, or `from_ticks` and `to_ticks`), and the `collection_id` of the stored collection it read.
- A read's `valid_from` and `valid_to` are the paths, in each row of that read, of its `Meta.ValidFrom` and `Meta.ValidTo`, empty when the row does not carry them.
- `entries` says, for each place in the rows, by its `path` of column positions, which reads its values came from, as positions in `reads`. Its `kind` says whether they passed unchanged (`ReadEntryKind.ROW`) or were computed from them (`COMPUTED`).
- A statement that reads no rows, such as a write, refuses the option with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported). A request that did not ask for them carries none, and `read_sources` is then `None`.

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. `on_statement_answered` receives each answer, the values among them:

```python
import os

import mnemic


def answered(answer: mnemic.StatementAnswer) -> None:
    outcome = "succeeded" if answer.succeeded else "failed"
    print(f"{answer.mql}: {outcome}, {len(answer.annotations)} values")


with mnemic.connect(os.environ["MNEMIC_URL"], on_statement_answered=answered) as shop:
    shop.execute("FROM [Shop].[Products]")
    try:
        shop.execute("FROM [Shop].[Missing]")
    except mnemic.UserError as missing:
        print(missing.code)
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `annotations` maps each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to an `int`, a `bool` or a `str`.

### Details

- It is called once for every statement whose answer arrived, the ones a transaction, a batch and a subscription send for you among them. A statement whose connection ended before its answer is not reported.
- It is called before the call that sent the statement returns, or before its rows end, while the client reads the connection. So it returns quickly. An exception it raises is dropped. In the blocking API a call it makes on the connection that calls it raises an `InterfaceError`, and a call of another thread whose timeout passes stops waiting for it.
- The asyncio API and the pools take the same argument.

## See also

- [Queries](../../MqlReference/queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT` in MQL.
- [Parameters](../../MqlReference/parameters.md) — how a statement names its values.
- [Statements from templates](../conventions.md#statements-from-templates) — the rule every client's templates follow.
- [Values](values.md) — the Python type of each value.
- [Your own types](types.md) — rows read into dataclasses.
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) — the frame that carries the values, and [statement answers](../conventions.md#statement-answers), the rule every client follows.
