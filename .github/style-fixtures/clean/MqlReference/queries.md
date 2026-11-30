# Queries

Read documents from a collection with `FROM`, and shape the answer with `WHERE`, `ORDER BY` and `SELECT`.

```
FROM <collection> [WHERE <condition>] [ORDER BY <field> [ASC | DESC]] [SKIP <n>] [LIMIT <n>] [SELECT <projection>] [AS OF <instant>]
```

```sql
FROM [Shop].[Products] WHERE [Price] < 3000 ORDER BY [Name] SELECT [Sku], [Name], [Price], [Stock], [Tags], [Dimensions]
```

A reference page may hold a longer sentence than a guide, since its readers look up one exact rule at a time, and this one stays under the sixty words that a reference sentence may hold, adding a clause about the planner, a clause about the index and one more clause about the session before it ends.

Each client's way: [.NET](../Clients/DotNet/queries.md), [TypeScript](../Clients/TypeScript/queries.md#read-rows), [Python](../Clients/Python/queries.md), [Go](../Clients/Go/queries.md), [Java](../Clients/Java/queries.md), [Rust](../Clients/Rust/queries.md) and [PHP][php].

Returns:

| Kind | Note |
|---|---|
| 'FullScan' | 'WHERE [Country] has no index; CREATE INDEX ON [Shop].[Customers] ([Country]) to enable SecondaryEquality, which the planner then takes for every query that filters on the field.' |

## See also

- [Clients](../Clients/README.md)

[php]: ../Clients/PHP/queries.md
