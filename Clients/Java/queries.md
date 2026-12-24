# Queries

Run a statement with `query`, which streams its rows, or with `execute`, which returns its whole answer.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

A query without `SELECT` returns whole documents, and each row ends with the column `Meta`, the document's revision and timestamps ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). A query with `SELECT` returns the columns it names.

## Read rows and run a statement

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Outcome;
import io.mnemic.client.Row;
import io.mnemic.client.Rows;
import java.math.BigDecimal;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String byPrice = """
                    FROM [Shop].[Products]
                    ORDER BY [Price] DESC
                    SELECT [Sku], [Price]""";
            try (Rows products = shop.query(byPrice)) {
                for (Row product : products) {
                    String sku = product.get("Sku", String.class);
                    BigDecimal price = product.get("Price", BigDecimal.class);
                    System.out.println(sku + " " + price);
                }
            }
            Outcome restocked = shop.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 12)
                    WHERE [Sku] = 'ELE-2001'""");
            System.out.println("restocked " + restocked.affectedCount());
        }
    }
}
```

It prints:

```text
ELE-2001 2490
CMP-1101 1490
CMP-1102 690
HOM-3001 540
HOM-3002 290
restocked 1
```

A `Row` holds the columns in their order:

- `get("Sku")` reads the column of exactly that name and no other, as a map looks a key up, and `get(0)` reads one by position.
- `get("Price", BigDecimal.class)` reads one as the class its MQL type decodes to, converting nothing ([values](values.md)).
- `columns()` names them, and `toMap()` is the row as a map in column order.

`execute` returns an `Outcome`. Its `kind()` says whether the statement affected documents, answered with rows or was done. `affectedCount()` is the number of documents a write changed, and `transactionId()` names the transaction a `BEGIN TRANSACTION` began. `rows()` holds the rows of a statement that answered with them, such as a write's `RETURNING`, which `statementOutcome()` marks.

`query` gives the same `Outcome` from its rows' `outcome()` once they ran out. A statement that answered without columns gives rows with none.

## Values travel as parameters

A value reaches a statement only as a parameter, so no value can change what the statement means. The text names each parameter with `@`, and a map gives the values by name, without the `@`:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.math.BigDecimal;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            var expensive = shop.execute(
                    """
                            FROM [Shop].[Products]
                            WHERE [Price] >= @minimum
                            SELECT [Sku]""",
                    Map.of("minimum", new BigDecimal("1000")));
            var middle = shop.execute(
                    """
                            FROM [Shop].[Products]
                            WHERE [Price] BETWEEN @low AND @high
                            SELECT [Sku]""",
                    Map.of("low", 500, "high", 1000));
            System.out.println(expensive.rows().size() + " expensive, " + middle.rows().size()
                    + " in the middle");
        }
    }
}
```

It prints:

```text
2 expensive, 2 in the middle
```

`Statement.of(mql, parameters)` holds a statement and its parameters for `query`, `execute` and a [batch](transactions.md#batches). A parameter's MQL type follows the Java class of its value, never the value itself: an `Integer` binds as an `INT32`, a `Long` as an `INT64` and a `BigDecimal` as a `DECIMAL`. The client refuses a value of a class MQL has no type for before anything is sent ([binding values](values.md#binding-values)).

## Building a statement

`Statement.builder()` writes a statement from parts:

- `text` appends MQL as written.
- `name` appends a bracketed name ([names](#names)).
- `value` appends a parameter, which `build` names `@p1`, `@p2` and so on. It skips every parameter the text already uses outside its strings, bracketed names and comments, so a parameter of your own named `@p2` keeps its name.
- `parameter(name, value)` binds a parameter the text names itself.

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Statement;
import java.math.BigDecimal;

public class Main {
    public static void main(String[] args) {
        BigDecimal limit = new BigDecimal("1000");
        Statement cheap = Statement.builder()
                .text("FROM ")
                .name("Shop", "Products")
                .text(" WHERE [Price] < ")
                .value(limit)
                .text(" ORDER BY [Sku]")
                .text(" SELECT [Sku]")
                .build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            System.out.println(cheap.text());
            System.out.println(shop.execute(cheap).rows().size() + " rows");
        }
    }
}
```

It prints:

```text
FROM [Shop].[Products] WHERE [Price] < @p1 ORDER BY [Sku] SELECT [Sku]
3 rows
```

### Details

- The builder reads its own text as MQL's lexer does, a `[` opening a name, an element marker or an array literal by the rules of [square brackets](../../MqlReference/syntax.md#square-brackets-names-and-arrays).
- So `value` may stand wherever a parameter can, including an element of an array literal, as in `text("SET ([Tags]: [").value(first).text("])")` or an array edit's `text("APPEND [").value(tag).text("]")`.
- It refuses a value inside a quoted string, a bracketed name or a comment, where no parameter can stand, and one touching a name. `build` refuses text that ends inside one.
- So `text("WHERE [Name] = '").value(name).text("'")` is an `IllegalArgumentException` rather than a quoted value. Write `text("WHERE [Name] = ").value(name)` instead.

## Names

The name of a collection or a field is no value and cannot be a parameter. `name` writes one as text, each part in brackets and the parts joined by dots:

```java title="src/main/java/Main.java"
import io.mnemic.client.MqlNames;
import io.mnemic.client.Statement;

public class Main {
    public static void main(String[] args) {
        Statement copy = Statement.builder()
                .text("UPDATE ")
                .name("Shop", "O'Brien's [EU]")
                .text(" SET ([Copy]: ")
                .name("1st")
                .text(", ALTER [Tags] (APPEND [")
                .value("new")
                .text("])) WHERE [Sku] = ")
                .value("ELE-2001")
                .build();
        System.out.println(copy.text());
        System.out.println(MqlNames.parse("[Sales [EU]]].[a]]b]"));
    }
}
```

It prints:

```text
UPDATE [Shop].[O'Brien's [EU]]] SET ([Copy]: ([1st]), ALTER [Tags] (APPEND [@p1])) WHERE [Sku] = @p2
[Sales [EU], a]b]
```

A name is written as MQL reads it between brackets ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)). Every character stands for itself, including spaces, punctuation, `'`, `[` and letters of any script, and each `]` of the name is doubled.

- The client refuses only a name MQL reads as no name, with an `IllegalArgumentException`: an empty one, one of white space alone, one that holds NUL and one that is not well-formed UTF-16.
- After a `:`, a `[` followed by the start of a value, such as a digit or `True`, opens an array. So there `name` writes a name that begins as a value does, such as `1st`, in parentheses, as the example's `[Copy]: ([1st])` shows.
- `name` refuses a name where a `[` opens an array anyway: where an element of an array literal begins, or after `DEFAULT`, `VECTOR` or an array edit's `APPEND`, `INSERT` or `REPLACE`.
- The builder reads a bracketed name to the first `]` that no other `]` follows, so a name that holds a `'` or a doubled `]` hides no parameter after it.
- `text` refuses text that starts with `]` right after a name, which would read as a `]` of the name. `text(" ]")` closes an array after it.

`MqlNames.bracket` writes one name the same way. `MqlNames.parse` reads bracketed names joined by dots back into their names, as the example reads `Sales [EU]` and `a]b` from a catalog's `[Sales [EU]]].[a]]b]`. `MqlNames.same` compares two names as MQL does, without regard to case. Text you build from your own names with `+` is sent as written.

## Integers

A Java integer binds as the MQL integer of its class, whatever its value: a `Byte` as `INT8`, a `Short` as `INT16`, an `Integer` as `INT32` and a `Long` as `INT64`. So arithmetic with a parameter follows its Java class:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            Row sums = shop.execute("""
                            FROM SERIES 1 TO 2 [s]
                            SELECT @big + 1 AS [Big], @small AS [Small], @three / 2 AS [Half]""",
                            Map.of("big", 1L << 62, "small", (short) 7, "three", 3))
                    .rows()
                    .getFirst();
            String small = sums.get("Small").getClass().getSimpleName();
            System.out.println(sums.get("Big") + " " + small + " " + sums.get("Half"));
        }
    }
}
```

It prints:

```text
4611686018427387905 Short 1
```

## Streaming rows

A query's rows arrive as the server sends them. A connection holds at most 1,024 rows or 4 MiB of each result that you have not read, which `ConnectionOptions.rowBuffer(rows, bytes)` changes. A result whose buffer is full stops the connection reading, so the server waits for a slow reader instead of your memory filling. Closing the rows before they end, by leaving their `try` block, cancels the rest of the statement:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import io.mnemic.client.Rows;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            long stoppedAt = -1;
            try (Rows steps = shop.query("""
                    FROM SERIES 0 TO 1000000 [s]
                    SELECT [Value]""")) {
                for (Row step : steps) {
                    if (Long.valueOf(3).equals(step.get("Value"))) {
                        stoppedAt = 3;
                        break;
                    }
                }
            }
            shop.ping();
            System.out.println("stopped at " + stoppedAt + ", and the connection goes on");
        }
    }
}
```

It prints:

```text
stopped at 3, and the connection goes on
```

### Details

- Rows are read once: as an iterator, as a `Stream` whose closing closes them, or into a list with `toList()`.
- Rows that nobody reads keep their connection from reading the answers behind them, so read them to their end or close them, best in a `try`-with-resources block.
- `cancel()` cancels the statement from any thread while another reads its rows, which then end with a `CancelledException`. A statement that had already run to completion, as a write's `RETURNING` has, keeps its rows, which are still read ([cancellation](cancellation.md)).
- `schema()` describes the result's columns ([the result schema](#the-result-schema)).
- An error that ends a query after some rows is thrown where the next row is read, and the rows before it are not a result.

## Rows into records

Rows decode into records of your own, which a `RecordDecoder` holds to the record's shape. `toList(decoder)` and `stream(decoder)` of the rows, and `rows(decoder)` of an `Outcome`, take one ([your own types](types.md#a-collections-type)).

## Nested documents

A field can hold an object of fields of its own or an array of values. A statement writes and reads them as it does any other field. The sample database's products carry their tags in an array, `[Tags]`, and, where they are known, their dimensions in an object, `[Dimensions]`.

A row holds an object as an unmodifiable `Map` of its fields in their order, an array as an unmodifiable `List` of its elements and a `NULL` object as `null`. A record of your own reads them as a record and a list ([nested objects and arrays](types.md#nested-objects-and-arrays)):

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import io.mnemic.client.Rows;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String nested = """
                    FROM [Shop].[Products]
                    WHERE [Sku] IN ('ELE-2001', 'HOM-3002')
                    ORDER BY [Sku]
                    SELECT [Sku], [Tags], [Dimensions]""";
            try (Rows products = shop.query(nested)) {
                for (Row product : products) {
                    System.out.println(product.get("Sku") + " " + product.get("Tags") + " "
                            + product.get("Dimensions"));
                }
            }
        }
    }
}
```

It prints:

```text
ELE-2001 [wireless] {Width=180, Height=200, Depth=80}
HOM-3002 [] null
```

A document literal writes an object as its fields in parentheses and an array as its elements in square brackets, and each value inside them may be a parameter ([document literals](../../MqlReference/document-literals.md)). A `Map` or a `List` is no parameter and is refused ([binding values](values.md#binding-values)). This program writes the keyboard's dimensions:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Dimensions]: ([Width]: @width, [Height]: @height, [Depth]: @depth))
                    WHERE [Sku] = @sku""",
                    Map.of("width", 440, "height", 40, "depth", 130, "sku", "CMP-1101"));
            System.out.println(shop.execute("""
                    FROM [Shop].[Products]
                    WHERE [Sku] = 'CMP-1101'""")
                    .rows()
                    .getFirst()
                    .get("Dimensions"));
            // Take the dimensions away again, so the sample stays as the README made it.
            shop.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Dimensions]: NULL)
                    WHERE [Sku] = 'CMP-1101'""");
        }
    }
}
```

It prints:

```text
{Width=440, Height=40, Depth=130}
```

A path of names reads a field inside an object, such as `[Dimensions].[Width]`, which is `null` where the object is `NULL`. Selected with `AS` it is a column of its own, and selected without `AS` the row holds the whole object it is in. `[]` after an array's name tests its elements, so `[Tags][] = 'wireless'` matches a product any of whose tags is `wireless` ([array queries](../../MqlReference/arrays.md)):

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String tagged = """
                    FROM [Shop].[Products]
                    WHERE [Tags][] = @tag
                    ORDER BY [Sku]
                    SELECT [Sku], [Dimensions].[Width] AS [Width]""";
            for (Row product : shop.execute(tagged, Map.of("tag", "wireless")).rows()) {
                System.out.println(product.get("Sku") + " " + product.get("Width"));
            }
        }
    }
}
```

It prints:

```text
CMP-1102 null
ELE-2001 180
```

`ALTER` edits an array in its document, element by element in the order its edits are written, without sending the whole array back ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). This edit gives the mouse the tag `ergonomic` and takes `usb-c` away. It deletes `ergonomic` before it appends it, so running it again leaves one, and the program edits the tags back at its end:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    UPDATE [Shop].[Products]
                    SET (ALTER [Tags] (
                      DELETE AS [tag] WHERE [tag] = @added,
                      APPEND [@added],
                      DELETE AS [tag] WHERE [tag] = @removed))
                    WHERE [Sku] = @sku""",
                    Map.of("added", "ergonomic", "removed", "usb-c", "sku", "CMP-1102"));
            System.out.println(shop.execute("""
                    FROM [Shop].[Products]
                    WHERE [Sku] = 'CMP-1102'""")
                    .rows()
                    .getFirst()
                    .get("Tags"));
            // Edit the tags back, so the sample stays as the README made it.
            shop.execute("""
                    UPDATE [Shop].[Products]
                    SET (ALTER [Tags] (
                      DELETE AS [tag] WHERE [tag] = @added,
                      APPEND [@removed]))
                    WHERE [Sku] = @sku""",
                    Map.of("added", "ergonomic", "removed", "usb-c", "sku", "CMP-1102"));
        }
    }
}
```

It prints:

```text
[wireless, ergonomic]
```

## The result schema

`schema()` of rows, and of an `Outcome` that holds rows, describes the result's columns as the server declares them before its rows ([result schema](../../Protocol/result-schema.md)). It is a `ResultSchema` of the package `io.mnemic.client.schema`, whose `columns()` are `Column`s:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Rows;
import io.mnemic.client.schema.Column;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                Rows products = shop.query("""
                        FROM [Shop].[Products]
                        ORDER BY [Sku]""")) {
            for (Column column : products.schema().columns()) {
                System.out.println(column.name() + " " + column.type()
                        + (column.primaryKey() ? " PRIMARY KEY" : "")
                        + (column.nullable() ? " NULLABLE" : "") + " "
                        + column.fields().stream().map(Column::name).toList());
            }
        }
    }
}
```

It prints:

```text
Sku STRING PRIMARY KEY []
Name STRING []
Price DECIMAL []
Stock INT32 []
Tags ARRAY []
Dimensions OBJECT NULLABLE [Width, Height, Depth]
Embedding VECTOR NULLABLE []
Meta OBJECT [ValidFrom, ValidTo, Revision, CreatedBy, Sealed, CreatedAt, SchemaVersion]
```

Each `Column` has:

- its `name()`, its `type()` as an `MqlType`, and whether it is `nullable()` or the `primaryKey()`;
- an object's nested `fields()` and an array's `element()`;
- the `reference()` a foreign key declares, the `enumId()` of an enum's field and the `defaultText()` of a declared default.

The schema's `polymorphic()` holds the subtypes of a polymorphic collection's rows, and its `readSources()` the [read sources](#read-sources) the request asked for.

## Request options

Beside a statement, a request can ask for a timeout, the total number of rows, a page of them and their [read sources](#read-sources), given as `RequestOptions` ([request options](../../MqlReference/connecting.md#request-options)). A `CancelHandle` can cancel it ([cancellation](cancellation.md)). None of these changes what the statement computes:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RequestOptions;
import io.mnemic.client.Rows;
import io.mnemic.client.Statement;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        RequestOptions firstPage = RequestOptions.builder()
                .timeout(Duration.ofSeconds(5))
                .includeTotalCount()
                .page(0, 1)
                .build();
        Statement customers = Statement.of("""
                FROM [Shop].[Customers]
                ORDER BY [Id]
                SELECT [Name]""");
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                Rows page = shop.query(customers, firstPage)) {
            System.out.println(page.toList().size() + " of " + page.totalCount().orElse(-1));
        }
    }
}
```

It prints:

```text
1 of 3
```

`includeTotalCount()` puts the number of rows the statement returns, all its pages together, in the rows' `totalCount()` once they ran out. `page(offset, limit)` sends at most `limit` of its rows, from `offset` on.

## Read sources

`readSources()` asks the server which read each column of a statement's rows came from ([read sources](../../MqlReference/read-sources.md)):

- how that read chose its versions, a `ReadSources.Mode` such as `CURRENT`, `AS_OF` an instant or over a `RANGE`;
- which collection it read;
- where each read's `Meta.ValidFrom` and `Meta.ValidTo` lie in the rows.

They arrive once, in the result schema's `readSources()`, a `ReadSources` of the package `io.mnemic.client.schema`, which is `null` when the request did not ask. Its `reads()` hold each read, with its `mode()`, the instant `at()` or the bounds `from()` and `to()` it resolved, in UTC ticks, and its `collectionId()`. Its `entries()` hold each place in the rows, by its `path()` of column positions, with the `reads()` its values came from:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Outcome;
import io.mnemic.client.RequestOptions;
import io.mnemic.client.Statement;
import io.mnemic.client.schema.ReadSources;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            Outcome products = shop.execute(
                    Statement.of("""
                            FROM [Shop].[Products]
                            ORDER BY [Sku]
                            SELECT [Sku], [Price]"""),
                    RequestOptions.builder().readSources().build());
            ReadSources sources = products.schema().orElseThrow().readSources();
            if (sources != null) {
                for (ReadSources.Read read : sources.reads()) {
                    System.out.println("read " + read.mode());
                }
                for (ReadSources.Entry entry : sources.entries()) {
                    System.out.println("column " + entry.path() + " from read " + entry.reads());
                }
            }
        }
    }
}
```

It prints:

```text
read CURRENT
...
```

Asking for them changes no row. A statement that reads no rows, such as a write, refuses the request with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported). Rows a query streams have them in their `schema()` too.

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. `ConnectionOptions`' `onStatementAnswered` receives each answer, the values among them:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Mnemic;
import io.mnemic.client.ServerException;

public class Main {
    public static void main(String[] args) {
        ConnectionOptions options = ConnectionOptions.builder()
                .onStatementAnswered(answer -> System.out.println(answer.mql() + ": "
                        + (answer.succeeded() ? "succeeded" : "failed") + ", "
                        + answer.annotations().size() + " values"))
                .build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
            shop.execute("FROM [Shop].[Products]");
            try {
                shop.execute("FROM [Shop].[Missing]");
            } catch (ServerException missing) {
                System.out.println(missing.code());
            }
        }
    }
}
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `annotations()` maps each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to a `Long`, a `Boolean` or a `String`.

### Details

- The handler is called once for every statement whose answer arrived, the ones a transaction, a batch and a subscription send for you among them. A statement whose connection ended before its answer is not reported.
- It is called before the call that sent the statement returns, or before its rows end. `succeeded()` is false for an error the server answered.
- It is called on the thread that reads the connection, which waits for it. So it returns quickly. What it throws is dropped, an `Error` and a checked exception that Kotlin throws included. A call it makes on that connection throws an `IllegalStateException`, and a call whose timeout passes stops waiting for the handler.
- A pool's connections call the handler of the `ConnectionOptions` that `PoolOptions.connection` gives, side by side.
- The client asks for the values when it connects ([features](../../Protocol/connection.md#features)). A server that sets none, or that predates them, answers with none, and `annotations()` is empty.

## See also

- [Queries](../../MqlReference/queries.md)
- [Parameters](../../MqlReference/parameters.md)
- [Statements from templates](../conventions.md#statements-from-templates)
- [Values](values.md)
- [Your own types](types.md)
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) and [statement answers](../conventions.md#statement-answers)
