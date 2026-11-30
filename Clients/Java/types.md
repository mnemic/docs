# Your own types

Read rows as records of your own, through a `RecordDecoder` that holds every row to the record's shape.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

MQL defines the schema, and a record describes the rows a statement returns. [Code generation](codegen.md) writes the same records, with their decoders, from the database's catalog.

## Read the columns a SELECT names

A record's decoder names the record's fields in the order its constructor takes them. Each field is a column a `SELECT` names, with the `Kind` of value it holds. `rows(decoder)` of an `Outcome` decodes every row:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import java.math.BigDecimal;
import java.util.List;

public class Main {
    record Price(String sku, BigDecimal price) {
        static final RecordDecoder<Price> DECODER = RecordDecoder.of(
                "Price",
                List.of(Field.of("Sku", Kind.STRING), Field.of("Price", Kind.DECIMAL)),
                values -> new Price(values.get(0), values.get(1)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String prices = """
                    FROM [Shop].[Products]
                    WHERE [Price] >= 1000
                    ORDER BY [Sku]
                    SELECT [Price], [Sku]""";
            for (Price price : shop.execute(prices).rows(Price.DECODER)) {
                System.out.println(price);
            }
        }
    }
}
```

It prints:

```text
Price[sku=CMP-1101, price=1490]
Price[sku=ELE-2001, price=2490]
```

The decoder checks each value before it makes the record of them, and `toList(decoder)` and `stream(decoder)` of streamed rows decode the same way.

### Details

- A column fills the field of exactly its name, or else the field of its name as MQL compares names ([names](../../Protocol/result-schema.md#names)). So a column `sku` fills the field `Sku`.
- The columns may come in any order, as the `SELECT` above gives `Price` before `Sku` ([decoding rows into models](../conventions.md#decoding-rows-into-models)).
- Each value must be of the Java class its field's kind decodes to ([values](values.md)).
- `Field.of` makes a field that is never NULL, whose component may be a primitive, such as `int`. `Field.nullable` makes one that may be NULL, whose component is a reference marked with JSpecify's `@Nullable`, `null` where the value is NULL.
- A field's `as` converts each value once it is checked, never a NULL, such as an object into a record of its own ([nested objects and arrays](#nested-objects-and-arrays)) or a value into an enum's member ([enums](#enums)).
- A record whose two fields are one name as MQL compares names is refused with an `IllegalArgumentException` when its decoder is made.

## A collection's type

A query without `SELECT` returns the whole row, which ends with the column `Meta`, an object of the row's version ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). A record of fewer columns refuses such a row with a `ShapeException`:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import io.mnemic.client.ShapeException;
import java.util.List;
import org.jspecify.annotations.Nullable;

public class Main {
    record Contact(String name, @Nullable String email) {
        static final RecordDecoder<Contact> DECODER = RecordDecoder.of(
                "Contact",
                List.of(Field.of("Name", Kind.STRING), Field.nullable("Email", Kind.STRING)),
                values -> new Contact(values.get(0), values.get(1)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            try {
                shop.execute("""
                        FROM [Shop].[Customers]
                        ORDER BY [Id]""").rows(Contact.DECODER);
            } catch (ShapeException refused) {
                System.out.println(refused.getMessage());
            }
            String contacts = """
                    FROM [Shop].[Customers]
                    ORDER BY [Id]
                    SELECT [Name], [Email]""";
            System.out.println(shop.execute(contacts).rows(Contact.DECODER).getFirst());
        }
    }
}
```

It prints:

```text
A row for Contact has the column Id, which the record does not.
Contact[name=Ada Lindqvist, email=ada@example.com]
```

The message names the first place the row differs: `A row for Contact has the column Id, which the record does not.` There are two fixes, and the program shows the first:

- Name the record's columns with `SELECT`, as the second query does.
- Give the record a component for every column of the row, `Meta` among them.

The client's `Meta` is that object as a record, whose `DECODER` the field's `as` takes. `revision()` is the version's number. `validFrom()` is `null` on a collection that is not temporal, and `validTo()` while the version is current:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Meta;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import java.time.LocalDate;
import java.util.List;
import org.jspecify.annotations.Nullable;

public class Main {
    record Customer(
            int id,
            String name,
            @Nullable String email,
            String country,
            LocalDate since,
            Meta meta) {
        static final RecordDecoder<Customer> DECODER = RecordDecoder.of(
                "Customer",
                List.of(
                        Field.of("Id", Kind.INT32),
                        Field.of("Name", Kind.STRING),
                        Field.nullable("Email", Kind.STRING),
                        Field.of("Country", Kind.STRING),
                        Field.of("Since", Kind.DATEONLY),
                        Field.of("Meta", Kind.OBJECT).as(Meta.DECODER::decodeObject)),
                values -> new Customer(
                        values.get(0), values.get(1), values.get(2), values.get(3), values.get(4),
                        values.get(5)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            for (Customer customer : shop.execute("""
                    FROM [Shop].[Customers]
                    ORDER BY [Id]""")
                    .rows(Customer.DECODER)) {
                System.out.println(customer.name() + ", " + customer.country() + " since "
                        + customer.since() + ", revision " + customer.meta().revision());
            }
        }
    }
}
```

It prints:

```text
Ada Lindqvist, SE since 2024-03-14, revision 1
Bruno Costa, PT since 2025-01-09, revision 1
Chen Wei, SE since 2025-06-30, revision 1
```

## Rows without a shape

A `RowDecoder` of your own is a function from a `Row` to its record. It decodes rows with no shape checked, reading each column as `get(column, type)` does:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RowDecoder;
import java.math.BigDecimal;

public class Main {
    record Price(String sku, BigDecimal price) {}

    public static void main(String[] args) {
        RowDecoder<Price> price =
                row -> new Price(row.get("Sku", String.class), row.get("Price", BigDecimal.class));
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String cheap = """
                    FROM [Shop].[Products]
                    WHERE [Price] < 500
                    ORDER BY [Sku]
                    SELECT [Sku], [Price]""";
            System.out.println(shop.execute(cheap).rows(price));
        }
    }
}
```

It prints:

```text
[Price[sku=HOM-3002, price=290]]
```

## Nested objects and arrays

An object a field holds is a record of its own, with a decoder of its own, whose `decodeObject` the field's `as` takes. It holds the object to the record's shape, the object's fields as its columns, as a row's decoder holds a row.

An array is a `List` of its elements. Its field is the elements' field made an `ARRAY` by `array(1)`, or by `array(2)` for an array of arrays, a `List` of `List`s. A product's tags are a `List<String>`, and its dimensions a record that is `null` where the product has none:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import java.util.List;
import org.jspecify.annotations.Nullable;

public class Main {
    record Dimensions(int width, int height, int depth) {
        static final RecordDecoder<Dimensions> DECODER = RecordDecoder.of(
                "Dimensions",
                List.of(
                        Field.of("Width", Kind.INT32),
                        Field.of("Height", Kind.INT32),
                        Field.of("Depth", Kind.INT32)),
                values -> new Dimensions(values.get(0), values.get(1), values.get(2)));
    }

    record Product(String sku, List<String> tags, @Nullable Dimensions dimensions) {
        static final RecordDecoder<Product> DECODER = RecordDecoder.of(
                "Product",
                List.of(
                        Field.of("Sku", Kind.STRING),
                        Field.of("Tags", Kind.STRING).array(1),
                        Field.nullable("Dimensions", Kind.OBJECT)
                                .as(Dimensions.DECODER::decodeObject)),
                values -> new Product(values.get(0), values.get(1), values.get(2)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String products = """
                    FROM [Shop].[Products]
                    WHERE [Sku] IN ('ELE-2001', 'HOM-3002')
                    ORDER BY [Sku]
                    SELECT [Sku], [Tags], [Dimensions]""";
            for (Product product : shop.execute(products).rows(Product.DECODER)) {
                Dimensions size = product.dimensions();
                String shape = size == null
                        ? "no dimensions"
                        : size.width() + " x " + size.height() + " x " + size.depth();
                System.out.println(product.sku() + " " + product.tags() + ", " + shape);
            }
        }
    }
}
```

It prints:

```text
ELE-2001 [wireless], 180 x 200 x 80
HOM-3002 [], no dimensions
```

No element of an array is NULL, so no element of the list is `null`, nor what a field's conversion makes of one. An empty array is an empty list, never `null`. `@Nullable` marks an array that may be NULL, never its elements.

## Enums

An MQL enum is a Java enum of yours whose members carry their values, since a row carries a member's value, an integer or a `UUID`, never its label ([enums](../../MqlReference/enums.md)). Its field is of the enum's underlying type, and its `as` finds the member of each value.

A Java enum is no parameter, so a statement binds a member's value ([binding values](values.md#binding-values)). The sample database's orders hold a member of `[Shop].[OrderStatus]` in `[Status]`:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import java.time.OffsetDateTime;
import java.util.List;
import java.util.Map;

public class Main {
    enum OrderStatus {
        PLACED(1),
        PAID(2),
        SHIPPED(3),
        DELIVERED(4),
        CANCELLED(5);

        private final int value;

        OrderStatus(int value) {
            this.value = value;
        }

        int value() {
            return value;
        }

        static OrderStatus of(int value) {
            for (OrderStatus member : values()) {
                if (member.value == value) {
                    return member;
                }
            }
            throw new IllegalArgumentException("No member of [Shop].[OrderStatus] has the value "
                    + value + ".");
        }
    }

    record Order(OffsetDateTime placedAt, OrderStatus status) {
        static final RecordDecoder<Order> DECODER = RecordDecoder.of(
                "Order",
                List.of(
                        Field.of("PlacedAt", Kind.DATETIME),
                        Field.of("Status", Kind.INT32)
                                .as(value -> OrderStatus.of((Integer) value))),
                values -> new Order(values.get(0), values.get(1)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String open = """
                    FROM [Shop].[Orders]
                    WHERE [CustomerId] = 1 AND [Status] <> @delivered
                    ORDER BY [PlacedAt]
                    SELECT [PlacedAt], [Status]""";
            Map<String, Object> delivered = Map.of("delivered", OrderStatus.DELIVERED.value());
            for (Order order : shop.execute(open, delivered).rows(Order.DECODER)) {
                System.out.println(order.placedAt() + " " + order.status());
            }
        }
    }
}
```

It prints:

```text
2026-03-18T08:05Z PAID
```

`value()` gives the value a member binds as, and the field's `as` reads a value back as its member. It refuses a value no member has with an `IllegalArgumentException`, which refuses the row. So it refuses a member a later migration adds until the Java enum gains it.

## Subtypes

A polymorphic collection's rows are a sealed interface of yours, whose methods are the fields every subtype has, and a record of each subtype, which has those fields and its own ([polymorphism](../../MqlReference/polymorphism.md)). The sample database's payments are by card or by invoice. A payment of either goes in with `SUBTYPE`, such as an invoice for the fourth order, which has none:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
                      [Id]: '30000000-0000-4000-8000-000000000004',
                      [OrderId]: '10000000-0000-4000-8000-000000000004',
                      [Amount]: 3980, [DueDays]: 14)""");
            Row invoice = shop.execute("""
                    FROM [Shop].[Payments]
                    WHERE [OrderId] = '10000000-0000-4000-8000-000000000004'
                    SELECT [_type], [Amount]""")
                    .rows()
                    .getFirst();
            System.out.println(invoice.get("_type") + " of " + invoice.get("Amount"));
            // Delete the invoice, so the payments stay as the README made them.
            shop.execute("""
                    DELETE FROM [Shop].[Payments]
                    WHERE [Id] = '30000000-0000-4000-8000-000000000004'""");
        }
    }
}
```

It prints:

```text
invoice of 3980
```

The program deletes the invoice at its end, so it runs again with the same result.

`RecordDecoder.variants` makes the interface's decoder from each subtype's record's decoder. It decodes a row as the record of the subtype its `_type` names, as MQL compares names, before it reads any other column.

Each record names every column a payment's row has, including `_type`, `Meta` and `Envelope`, since a decoder refuses a row of another shape. `Envelope` is the document's subtype fields as stored bytes ([the row a collection with subtypes returns](../../MqlReference/polymorphism.md#the-row-a-collection-with-subtypes-returns)). Each record marks its subtype's own field with `extension()`, which a row holds in its `extension()` ([values](values.md)). A `switch` over the interface, which the compiler holds to cover both records, reads `amount()`, which every payment has, and the field only its subtype has:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Meta;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import java.math.BigDecimal;
import java.util.List;
import java.util.UUID;

public class Main {
    sealed interface Payment permits CardPayment, InvoicePayment {
        RecordDecoder<Payment> DECODER = RecordDecoder.variants(
                "Payment",
                "_type",
                List.of(
                        RecordDecoder.variant("card", CardPayment.DECODER),
                        RecordDecoder.variant("invoice", InvoicePayment.DECODER)));

        UUID id();

        BigDecimal amount();
    }

    record CardPayment(
            String type, UUID id, UUID orderId, BigDecimal amount, String last4, Meta meta,
            byte[] envelope)
            implements Payment {
        static final RecordDecoder<CardPayment> DECODER = RecordDecoder.of(
                "CardPayment",
                List.of(
                        Field.of("_type", Kind.STRING),
                        Field.of("Id", Kind.GUID),
                        Field.of("OrderId", Kind.GUID),
                        Field.of("Amount", Kind.DECIMAL),
                        Field.of("Last4", Kind.STRING).extension(),
                        Field.of("Meta", Kind.OBJECT).as(Meta.DECODER::decodeObject),
                        Field.of("Envelope", Kind.BYTES)),
                values -> new CardPayment(
                        values.get(0), values.get(1), values.get(2), values.get(3), values.get(4),
                        values.get(5), values.get(6)));
    }

    record InvoicePayment(
            String type, UUID id, UUID orderId, BigDecimal amount, int dueDays, Meta meta,
            byte[] envelope)
            implements Payment {
        static final RecordDecoder<InvoicePayment> DECODER = RecordDecoder.of(
                "InvoicePayment",
                List.of(
                        Field.of("_type", Kind.STRING),
                        Field.of("Id", Kind.GUID),
                        Field.of("OrderId", Kind.GUID),
                        Field.of("Amount", Kind.DECIMAL),
                        Field.of("DueDays", Kind.INT32).extension(),
                        Field.of("Meta", Kind.OBJECT).as(Meta.DECODER::decodeObject),
                        Field.of("Envelope", Kind.BYTES)),
                values -> new InvoicePayment(
                        values.get(0), values.get(1), values.get(2), values.get(3), values.get(4),
                        values.get(5), values.get(6)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String payments = """
                    FROM [Shop].[Payments]
                    ORDER BY [Amount]""";
            for (Payment payment : shop.execute(payments).rows(Payment.DECODER)) {
                switch (payment) {
                    case CardPayment card ->
                        System.out.println(card.amount() + " by card ending " + card.last4());
                    case InvoicePayment invoice ->
                        System.out.println(
                                invoice.amount() + " due in " + invoice.dueDays() + " days");
                }
            }
        }
    }
}
```

It prints:

```text
690 by card ending 1881
1490 due in 30 days
3870 by card ending 4242
```

A row whose `_type` names no subtype of the decoder's is refused. A polymorphic field, an object whose own `_type` names its subtype, decodes the same way through the interface decoder's `decodeObject`, the object holding its subtype's own fields beside the others. [Code generation](codegen.md#subtypes) writes the same interface and records from the catalog.

## When a row has another shape

A decoder refuses a row of another shape than its record's with a `ShapeException`, an `IllegalArgumentException` whose message names the first place the row differs. So a record never comes back half filled. A row differs when it has:

- a column missing or extra, as a `SELECT` of other columns gives;
- a value of another type;
- NULL where the record allows none, including an array's element, which is never NULL;
- a value its field's conversion refuses, such as an enum value no member has;
- a `_type` that is missing or names no subtype.

It refuses where the row is decoded: in `toList(decoder)` and `rows(decoder)`, and where a stream of `stream(decoder)` reaches the row:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RecordDecoder;
import io.mnemic.client.RecordDecoder.Field;
import io.mnemic.client.RecordDecoder.Kind;
import io.mnemic.client.ShapeException;
import java.util.List;

public class Main {
    record Stock(String sku, int count) {
        static final RecordDecoder<Stock> DECODER = RecordDecoder.of(
                "Stock",
                List.of(Field.of("Sku", Kind.STRING), Field.of("Stock", Kind.INT32)),
                values -> new Stock(values.get(0), values.get(1)));
    }

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            for (String query : List.of(
                    """
                            FROM [Shop].[Products]
                            ORDER BY [Sku]
                            SELECT [Sku]""",
                    """
                            FROM [Shop].[Products]
                            ORDER BY [Sku]
                            SELECT [Sku], [Price] AS [Stock]""")) {
                try {
                    shop.execute(query).rows(Stock.DECODER);
                } catch (ShapeException refused) {
                    System.out.println(refused.getMessage());
                }
            }
        }
    }
}
```

It prints:

```text
A row for Stock lacks the column Stock.
Stock.Stock is a BigDecimal 1490, not an INT32 Integer.
```

A decoder finds the first difference in the order every Mnemic client finds it ([decoding rows into models](../conventions.md#decoding-rows-into-models)):

1. a polymorphic row's `_type`;
2. a column, in the row's order, that no field takes or whose field an earlier column took;
3. the first field, in the record's order, that no column fills;
4. the values, field by field in the record's order, a nested object's names before its values.

So it reads a row's names before any of its values, and never reports a value of another type for a row whose columns are not the record's.

A record is held to each row as it is decoded, never to the catalog. A migration that changes a collection's shape makes its rows refuse to decode into a record of the shape before it, at the first place they differ, rather than decode wrongly. A field the migration adds is a column the record does not have, until the record gains it.

## See also

- [Decoding rows into models](../conventions.md#decoding-rows-into-models)
- [Code generation](codegen.md)
- [Values](values.md)
- [Subtypes](../../MqlReference/polymorphism.md)
- [Enums](../../MqlReference/enums.md)
