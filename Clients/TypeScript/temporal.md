# Temporal collections

Read a document as it was at any instant, and schedule a change ahead, in a collection that keeps every version of each document.

These examples run on the sample database your [README](README.md#the-examples-collections) created. Its `[Shop].[Prices]` is temporal: it holds each product's price over time. A version is valid from one instant until the next version takes over ([temporal queries](../../MqlReference/temporal.md)).

## Read the past

`AS OF` reads the versions valid at an instant, and a query without it reads the versions valid now:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const [now] = await shop.query(mql`FROM [Shop].[Prices]
WHERE [Sku] = ${'ELE-2001'}
SELECT [Price]`).all();
const [then] = await shop.query(mql`FROM [Shop].[Prices]
AS OF ${new Date(Date.UTC(2026, 1, 1))}
WHERE [Sku] = ${'ELE-2001'}
SELECT [Price]`).all();

console.log(`${String(now?.['Price'])} now, ${String(then?.['Price'])} on 1 February 2026`);
```

It prints:

```text
2490 now, 2690 on 1 February 2026
```

## List a document's versions

Every row of a temporal collection carries the instants its version is valid between in its `Meta` column: `ValidFrom`, where the version starts, and `ValidTo`, where it ends, `null` for a version without an end. `IN BETWEEN` reads every version that overlaps a range. So a range from the first instant to the last lists all of a document's versions, which `ORDER BY [Meta].[ValidFrom]` puts oldest first:

```ts
import { createClient, mql, type DateTime } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const versions = await shop.query(mql`FROM [Shop].[Prices]
IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
WHERE [Sku] = ${'CMP-1102'}
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To]`).all();

for (const version of versions) {
  const to = version['To'] as DateTime | null;
  const end = to?.toString() ?? 'open end';
  console.log(`${String(version['Price'])} from ${String(version['From'])} to ${end}`);
}
```

It prints:

```text
790 from 2026-01-01T00:00:00.0000000+00:00 to 2026-02-15T00:00:00.0000000+00:00
690 from 2026-02-15T00:00:00.0000000+00:00 to open end
```

A range between two instants lists the versions that overlap it, half-open: `IN BETWEEN @from AND @to` reads a version valid at any instant from `@from` up to, but not including, `@to`.

## Write versions

A document inserted without an instant is valid from the moment it is written. `VALID FROM` gives the instant its first version starts at, which may lie in the past. Here the first program's coffee set gets its price from 1 June 2026:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await shop.execute(mql`INSERT INTO [Shop].[Prices]
  ([Sku]: ${'HOM-3001'}, [Price]: 540)
VALID FROM ${new Date(Date.UTC(2026, 5, 1))}
ON CONFLICT DO NOTHING`);

const [price] = await shop.query(mql`FROM [Shop].[Prices]
WHERE [Sku] = ${'HOM-3001'}
SELECT [Price], [Meta].[ValidFrom] AS [From]`).all();
console.log(`${String(price?.['Price'])} from ${String(price?.['From'])}`);

// End the price, so the prices valid now stay as the README made them.
await shop.execute(`DELETE FROM [Shop].[Prices]
WHERE [Sku] = 'HOM-3001'`);
```

It prints:

```text
540 from 2026-06-01T00:00:00.0000000+00:00
```

Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there.

`VALID FROM … TO …` writes a version over a range of its own, in place of what the document held then, and leaves its versions before and after the range as they were ([INSERT](../../MqlReference/dml.md#insert)). Here the keyboard is on sale for July 2026, and costs 1490 again from August:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const from = new Date(Date.UTC(2026, 6, 1));
const to = new Date(Date.UTC(2026, 7, 1));
await shop.execute(mql`INSERT INTO [Shop].[Prices]
  ([Sku]: ${'CMP-1101'}, [Price]: 1290)
VALID FROM ${from} TO ${to}`);

for (const day of [new Date(Date.UTC(2026, 6, 15)), new Date(Date.UTC(2026, 7, 15))]) {
  const [price] = await shop.query(mql`FROM [Shop].[Prices]
AS OF ${day}
WHERE [Sku] = ${'CMP-1101'}
SELECT [Price]`).all();
  console.log(`${day.toISOString().slice(0, 10)}: ${String(price?.['Price'])}`);
}

// Put the price back as the README made it: 1490 from the start of 2026 on.
await shop.execute(`INSERT INTO [Shop].[Prices] ([Sku]: 'CMP-1101', [Price]: 1490)
VALID FROM '2026-01-01T00:00:00Z'`);
```

It prints:

```text
2026-07-15: 1290
2026-08-15: 1490
```

## Schedule a change

An update given `VALID FROM` takes effect at that instant instead. The version valid then ends at it, and the new one lasts as long as that one would have. `CANCEL VERSION AT` removes a version that has not taken effect yet, by the instant it starts at, and `UPDATE PREVIOUS VALID TO NULL` gives the version before it its open end again ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)). So this program leaves the prices as it found them, and prints the same each time it runs:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await shop.execute(mql`UPDATE [Shop].[Prices]
SET ([Price]: 2290)
WHERE [Sku] = 'ELE-2001'
VALID FROM DATEADD('MONTH', 1, NOW)`);

const nextMonth = mql`FROM [Shop].[Prices] AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
WHERE [Sku] = 'ELE-2001'
SELECT [Price], [Meta].[ValidFrom] AS [From]`;
const [now] = await shop.query(mql`FROM [Shop].[Prices]
WHERE [Sku] = 'ELE-2001'
SELECT [Price]`).all();
const [then] = await shop.query(nextMonth).all();
console.log(`${String(now?.['Price'])} now, ${String(then?.['Price'])} next month`);

await shop.execute(mql`CANCEL VERSION AT ${then?.['From'] ?? null} FROM [Shop].[Prices]
WHERE [Sku] = 'ELE-2001'
UPDATE PREVIOUS VALID TO NULL`);
const [kept] = await shop.query(nextMonth).all();
console.log(`${String(kept?.['Price'])} next month once cancelled`);
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way.

## End a document

`DELETE` ends the document's current version at the moment it runs and keeps its history, so a read at an earlier instant still finds it. Here a price the program writes ends, so the sample's prices stay as they were:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await shop.execute(mql`INSERT INTO [Shop].[Prices] ([Sku]: 'OUT-4002', [Price]: 320)`);
const [written] = await shop.query(mql`FROM [Shop].[Prices]
WHERE [Sku] = 'OUT-4002'
SELECT [Meta].[ValidFrom] AS [From]`).all();

await shop.execute(mql`DELETE FROM [Shop].[Prices]
WHERE [Sku] = 'OUT-4002'`);

const gone = await shop.query(mql`FROM [Shop].[Prices] AS OF DATEADD('SECOND', 1, NOW)
WHERE [Sku] = 'OUT-4002'`).all();
const [kept] = await shop.query(mql`FROM [Shop].[Prices] AS OF ${written?.['From'] ?? null}
WHERE [Sku] = 'OUT-4002'
SELECT [Price]`).all();
const price = String(kept?.['Price']);
console.log(`Gone now: ${String(gone.length === 0)}, and ${price} when it was written`);
```

It prints:

```text
Gone now: true, and 320 when it was written
```

## See also

- [Temporal queries](../../MqlReference/temporal.md) — `AS OF`, `IN BETWEEN` and the writes that set a version's validity.
- [Insert, update and delete](../../MqlReference/dml.md) — `VALID FROM` on `INSERT`, `UPDATE` and `DELETE`.
- [Values](values.md) — the `DateTime` a version's `Meta` instants arrive as.
