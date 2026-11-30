# Values

Read every MQL value as a Java value that holds it exactly, and bind each parameter by its Java class.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read a row's values

Every value a row carries arrives as a Java value that holds it exactly, and every conversion that could change a value is a call you make. `row.get(column, type)` reads a value as the class its MQL type decodes to, converting nothing:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.util.Map;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        UUID first = UUID.fromString("10000000-0000-4000-8000-000000000001");
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            Row order = shop.execute("""
                    FROM [Shop].[Orders]
                    WHERE [Id] = @id""", Map.of("id", first))
                    .rows()
                    .getFirst();
            OffsetDateTime placed = order.get("PlacedAt", OffsetDateTime.class);
            LocalDate delivered = order.get("DeliverOn", LocalDate.class);
            Integer status = order.get("Status", Integer.class);
            System.out.println(placed + ", delivered " + delivered + ", status " + status);
            Row product = shop.execute("""
                    FROM [Shop].[Products]
                    WHERE [Sku] = 'ELE-2001'""")
                    .rows()
                    .getFirst();
            BigDecimal price = product.get("Price", BigDecimal.class);
            System.out.println(price + " has scale " + price.scale());
        }
    }
}
```

It prints:

```text
2026-03-02T09:15Z, delivered 2026-03-05, status 4
2490 has scale 0
```

| MQL type | Java |
|---|---|
| `BOOL` | `Boolean` |
| `INT8`, `INT16`, `INT32`, `INT64` | `Byte`, `Short`, `Integer`, `Long` |
| `FLOAT32`, `FLOAT64` | `Float`, `Double`, their bits unchanged |
| `DECIMAL` | `BigDecimal`, with its scale |
| `DATETIME` | `OffsetDateTime`, with its offset |
| `DATEONLY` | `LocalDate` |
| `TIMEONLY` | `LocalTime` |
| `GUID` | `UUID` |
| `STRING` | `String` |
| `BYTES` | `byte[]` |
| `VECTOR` | `float[]` |
| `OBJECT` | an unmodifiable `Map<String, Object>`, its fields in their order |
| `ARRAY` | an unmodifiable `List<Object>` of its elements, none of them `null` |
| a pinned reference | `PinnedReference`, its `key()` and its `revision()` |
| `NULL` | `null` |

### Details

- A value that is no instance of the class asked for is refused with a `ClassCastException`.
- The enum `MqlType` names MQL's types, as a result schema's columns name theirs ([the result schema](queries.md#the-result-schema)) and a change notification its key's.
- No element of an array is NULL. An array that may be NULL is `null` when it is, and an empty array is an empty list, never `null`.
- A value of an enum field is the member's underlying value, an integer or a `UUID`, never its label ([enums](../../MqlReference/enums.md)). A Java enum of yours reads it as its member ([enums](types.md#enums)).
- A row of a polymorphic collection holds the base fields as its columns and the fields of its own subtype in `row.extension()`. A sealed interface's decoder returns it as its subtype's record ([subtypes](types.md#subtypes)).

## Decimals

A `DECIMAL` is a `BigDecimal` that keeps its scale. So `1.0` and `1.00` are different values that `compareTo` finds equal, as in MQL, and that `equals` tells apart.

- MQL also has a negative zero, such as `-0.00`, which `BigDecimal` cannot hold. It decodes as `Decimals.negativeZero(2)`, a `BigDecimal` that is the zero of its scale in every operation, including `equals` and `hashCode`. It prints as `-0.00` and binds with its sign, and `Decimals.isNegativeZero` tells it from `0.00`.
- A `BigDecimal` binds with its scale, and one of a negative scale as the same value at scale 0.
- One with a scale above 28 or an unscaled value of 2^96 or more is refused, since a `DECIMAL` cannot hold it.
- A `BigInteger` binds as a `DECIMAL` of scale 0.

## Dates and times

A `DATETIME` is an `OffsetDateTime` that keeps the offset it was written with. Every `DATETIME` fits one exactly: an instant in 100-nanosecond ticks from year 1 to 9999, and an offset of whole minutes within ±14:00. An `Instant` binds as a `DATETIME` at offset 0.

The client refuses a value that would change rather than round it: nanoseconds below the 100-nanosecond tick, an offset with seconds, or a year outside 1 to 9999. A `LocalDateTime` has no offset and a `ZonedDateTime` a zone no `DATETIME` keeps, so both are refused. Choose the offset with `atOffset` or `toOffsetDateTime`:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            LocalDateTime wall = LocalDateTime.of(2024, 6, 15, 9, 0);
            String echo = """
                    FROM SERIES 1 TO 2 [s]
                    SELECT @at AS [At]""";
            try {
                shop.execute(echo, Map.of("at", wall));
            } catch (IllegalArgumentException refused) {
                boolean named = refused.getMessage().startsWith("The parameter @at");
                System.out.println("refused: " + named);
            }
            OffsetDateTime at = wall.atOffset(ZoneOffset.ofHours(2));
            System.out.println(shop.execute(echo, Map.of("at", at)).rows().getFirst().get("At"));
        }
    }
}
```

It prints:

```text
refused: true
2024-06-15T09:00+02:00
```

The client refuses the `LocalDateTime` with `The parameter @at cannot be bound: A LocalDateTime has no offset to bind a DATETIME with; bind an OffsetDateTime or an Instant.`

A `DATEONLY` is a `LocalDate` and a `TIMEONLY` a `LocalTime`, whose nanoseconds are a multiple of 100.

## GUIDs

A `GUID` is a `java.util.UUID`, which binds as a `GUID` and travels as the 16 bytes of an RFC 9562 UUID in network order.

## Binding values

A parameter's MQL type follows the Java class of its value, never the value:

| Java | Parameter |
|---|---|
| `null` | NULL |
| `Boolean` | `BOOL` |
| `Byte`, `Short`, `Integer`, `Long` | `INT8`, `INT16`, `INT32`, `INT64` |
| `Float`, `Double` | `FLOAT64`, the same value |
| `BigDecimal` | `DECIMAL`, with its scale |
| `BigInteger` | `DECIMAL` of scale 0 |
| `String` | `STRING` |
| `byte[]` | `BYTES` |
| `float[]` | `VECTOR` |
| `UUID` | `GUID` |
| `OffsetDateTime`, `Instant` | `DATETIME`, with its offset or at offset 0 |
| `LocalDate`, `LocalTime` | `DATEONLY`, `TIMEONLY` |

The client refuses any other value with an `IllegalArgumentException` that says what to bind instead, before anything is sent:

- A `Character` and a Java enum have no MQL type, so an enum binds as its value, as a Java enum's `value()` gives it ([enums](types.md#enums)).
- A map and a list are written in the text, as a document literal and an array literal whose scalars are parameters ([nested documents](queries.md#nested-documents)).
- A pinned reference is written as `PIN(@id, @revision)`, whose key and revision are parameters ([pinned references](../../MqlReference/ddl.md#pinned-references-pinned-references)).
- A string with a lone surrogate, and a `VECTOR` that is empty, longer than 32,768 or holds a NaN or an infinity, are refused the same way.

## See also

- [Parameters](../../MqlReference/parameters.md)
- [Values](../../Protocol/values.md) in the protocol
- [Queries](queries.md)
- [Your own types](types.md)
