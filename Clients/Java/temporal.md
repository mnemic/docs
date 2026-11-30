# Temporal collections

Read a document as it was at any instant, and write versions that take effect at instants you choose, in a temporal collection.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

A temporal collection keeps every version of each document. A version is valid from one instant until the next version takes over, so the collection answers what a document was at any instant, and holds changes that are scheduled to take effect later. The sample database's `[Shop].[Prices]` is one: it keeps each price a product had ([temporal queries](../../MqlReference/temporal.md)).

## Read the past

`AS OF` reads the versions valid at an instant, and a read without it the versions valid now:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.time.OffsetDateTime;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String then = """
                    FROM [Shop].[Prices] AS OF @at
                    WHERE [Sku] IN ('CMP-1102', 'ELE-2001')
                    ORDER BY [Sku]
                    SELECT [Sku], [Price]""";
            OffsetDateTime february = OffsetDateTime.parse("2026-02-01T00:00:00Z");
            for (Row price : shop.execute(then, Map.of("at", february)).rows()) {
                System.out.println("on 2026-02-01 " + price.get("Sku") + " " + price.get("Price"));
            }
            String now = """
                    FROM [Shop].[Prices]
                    WHERE [Sku] IN ('CMP-1102', 'ELE-2001')
                    ORDER BY [Sku]
                    SELECT [Sku], [Price]""";
            for (Row price : shop.execute(now).rows()) {
                System.out.println("now " + price.get("Sku") + " " + price.get("Price"));
            }
        }
    }
}
```

It prints:

```text
on 2026-02-01 CMP-1102 790
on 2026-02-01 ELE-2001 2690
now CMP-1102 690
now ELE-2001 2490
```

The instant is a `DATETIME` parameter, which an `OffsetDateTime` or an `Instant` binds as. The client refuses one that holds nanoseconds below the 100-nanosecond tick, so truncate an instant read from the clock first ([dates and times](values.md#dates-and-times)).

## List a document's versions

`IN BETWEEN` reads every version that overlaps a range of instants, the range's end left out, so a range over the whole timeline reads every version of a document. `[Meta].[ValidFrom]` and `[Meta].[ValidTo]` are the instants a version is valid between, `ValidTo` `null` for a version with no end ([Meta fields](../../MqlReference/system-collections.md#meta-fields)):

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.time.OffsetDateTime;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String versions = """
                    FROM [Shop].[Prices]
                      IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
                    WHERE [Sku] = 'ELE-2001'
                    ORDER BY [Meta].[ValidFrom]
                    SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To]""";
            for (Row version : shop.execute(versions).rows()) {
                OffsetDateTime from = version.get("From", OffsetDateTime.class);
                OffsetDateTime to = version.get("To", OffsetDateTime.class);
                System.out.println(version.get("Price") + " from " + from.toLocalDate() + " to "
                        + (to == null ? "open end" : to.toLocalDate().toString()));
            }
        }
    }
}
```

It prints:

```text
2690 from 2026-01-01 to 2026-03-01
2490 from 2026-03-01 to open end
```

A range between two instants lists the prices valid during it, and `[Meta].[Revision]` is a version's number:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.time.OffsetDateTime;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String history = """
                    FROM [Shop].[Prices] IN BETWEEN @from AND @to
                    WHERE [Sku] = @sku
                    ORDER BY [Meta].[ValidFrom]
                    SELECT [Price]""";
            Map<String, Object> february = Map.of(
                    "from", OffsetDateTime.parse("2026-02-01T00:00:00Z"),
                    "to", OffsetDateTime.parse("2026-03-01T00:00:00Z"),
                    "sku", "CMP-1102");
            System.out.println(shop.execute(history, february).rows().stream()
                    .map(price -> price.get("Price"))
                    .toList());
        }
    }
}
```

It prints:

```text
[790, 690]
```

## Write versions

A document inserted without an instant is valid from the moment it is written. `VALID FROM … TO …` writes a version of a document over a range of its own, in place of what the document held then, and leaves its versions before and after the range as they were ([INSERT](../../MqlReference/dml.md#insert)). This program puts the mug set on sale for June 2026:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.time.OffsetDateTime;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3002', [Price]: 240)
                    VALID FROM @from TO @to""",
                    Map.of(
                            "from", OffsetDateTime.parse("2026-06-01T00:00:00Z"),
                            "to", OffsetDateTime.parse("2026-07-01T00:00:00Z")));
            String versions = """
                    FROM [Shop].[Prices]
                      IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-08-01T00:00:00Z'
                    WHERE [Sku] = 'HOM-3002'
                    ORDER BY [Meta].[ValidFrom]
                    SELECT [Price], [Meta].[ValidFrom] AS [From]""";
            for (Row version : shop.execute(versions).rows()) {
                OffsetDateTime from = version.get("From", OffsetDateTime.class);
                System.out.println(version.get("Price") + " from " + from.toLocalDate());
            }
            // Put the price back as the README made it: 290 from the start of 2026 on.
            shop.execute("""
                    INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3002', [Price]: 290)
                    VALID FROM '2026-01-01T00:00:00Z'""");
        }
    }
}
```

It prints:

```text
290 from 2026-01-01
240 from 2026-06-01
290 from 2026-07-01
```

For June the mug set costs 240, and before and after it 290. Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there.

## Schedule a change

An update given `VALID FROM` takes effect at that instant instead. The version valid then ends at it, and the new one lasts as long as that one would have. `CANCEL VERSION AT` removes a version that has not taken effect yet, by the instant it starts at, and `UPDATE PREVIOUS VALID TO NULL` gives the version before it its open end again ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)). So this program leaves the prices as it found them, and prints the same each time it runs:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        String nextMonth = """
                FROM [Shop].[Prices] AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
                WHERE [Sku] = 'ELE-2001'
                SELECT [Price], [Meta].[ValidFrom] AS [From]""";
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    UPDATE [Shop].[Prices]
                    SET ([Price]: 2290)
                    WHERE [Sku] = 'ELE-2001'
                    VALID FROM DATEADD('MONTH', 1, NOW)""");
            Object now = shop.execute("""
                    FROM [Shop].[Prices]
                    WHERE [Sku] = 'ELE-2001'
                    SELECT [Price]""")
                    .rows()
                    .getFirst()
                    .get("Price");
            Row then = shop.execute(nextMonth).rows().getFirst();
            System.out.println(now + " now, " + then.get("Price") + " next month");

            shop.execute("""
                    CANCEL VERSION AT @at FROM [Shop].[Prices]
                    WHERE [Sku] = 'ELE-2001'
                    UPDATE PREVIOUS VALID TO NULL""",
                    Map.of("at", then.get("From")));
            Object kept = shop.execute(nextMonth).rows().getFirst().get("Price");
            System.out.println(kept + " next month once cancelled");
        }
    }
}
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way.

## End a document

`DELETE` ends the document's current version at the moment it runs and keeps its history: a read at an earlier instant still finds it ([DELETE](../../MqlReference/dml.md#delete)). This program reads both instants from the server, the version's `[Meta].[ValidFrom]` and the `[Meta].[ValidTo]` the delete gave it, so no clock but the server's decides:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("INSERT INTO [Shop].[Prices] ([Sku]: 'OUT-4002', [Price]: 320)");
            shop.execute("""
                    DELETE FROM [Shop].[Prices]
                    WHERE [Sku] = 'OUT-4002'""");
            Row ended = shop.execute("""
                    FROM [Shop].[Prices]
                      IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
                    WHERE [Sku] = 'OUT-4002'
                    ORDER BY [Meta].[ValidFrom] DESC
                    SELECT [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To]""")
                    .rows()
                    .getFirst();
            String at = """
                    FROM [Shop].[Prices] AS OF @at
                    WHERE [Sku] = 'OUT-4002'
                    SELECT [Price]""";
            Object before = shop.execute(at, Map.of("at", ended.get("From"))).rows().getFirst()
                    .get("Price");
            boolean gone = shop.execute(at, Map.of("at", ended.get("To"))).rows().isEmpty();
            System.out.println(before + " before the delete, gone after it: " + gone);
        }
    }
}
```

It prints:

```text
320 before the delete, gone after it: true
```

## See also

- [Temporal queries](../../MqlReference/temporal.md)
- [Meta fields](../../MqlReference/system-collections.md#meta-fields)
- [Values](values.md)
- [Subscriptions](subscriptions.md)
