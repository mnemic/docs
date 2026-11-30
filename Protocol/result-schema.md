# Result schema

This page says how the server describes the columns of a result before it sends the rows: their names, their types, how they nest, and what else MQL knows about each of them. A row carries only values, so a client needs that description to read the [rows](rows.md). The server sends it once per result, in the [result schema frame](requests.md#result-schema-frame). The frame's payload after its 4-byte request id is the encoding this page defines, and it runs to the end of the frame with no bytes left over.

Byte layouts use the manual's bracket notation ([notation](framing.md#notation)): `[2 count]` is a 2-byte field, little-endian. Text in a result schema is a short string, `[2 n][n bytes]`: a signed 16-bit length from 0 to 32,767 followed by that many bytes of strict UTF-8 ([length prefixes](framing.md#length-prefixes), [strict UTF-8](framing.md#strict-utf-8)). Unless this page says otherwise, a count is a signed 16-bit integer and a negative count is malformed.

The payload is, in order:

```
[header][polymorphic mapping, if flagged][2 fieldCount][fields][read sources, if flagged]
```

## Header

| Bytes | Field | Meaning |
|-------|-------|---------|
| 0 | magic | `FF`. Any other value is malformed. |
| 1 | format version | `01`. Any other value is malformed. |
| 2–5 | schema version | Signed 32-bit, 0 or more: the version of the collection schema the rows were read under, informative only. It changes nothing in the layout, and two different result schemas can carry the same version. |
| 6–7 | collection flags | Unsigned 16-bit ([collection flags](#collection-flags)). |

## Collection flags

| Bit | Value | Meaning |
|-----|-------|---------|
| 0 | `0x0001` | A [polymorphic mapping](#polymorphic-mapping) follows the header: the rows are rows of a polymorphic collection. |
| 1 | `0x0002` | Never set in a result schema. A set bit is malformed. |
| 2 | `0x0004` | A [read sources](#read-sources) section follows the top-level fields. |
| 3 | `0x0008` | Every field carries an [extended-flags byte](#extended-flags). The server sets this bit exactly when some field, at any depth, in an element or in a subtype, sets an extended flag. |

Bits 4 to 15 are zero. A set bit is malformed. Bit 3 changes the layout of every field, so a client must read it before the first field.

## Polymorphic mapping

When collection flag bit 0 is set, the header is followed by the mapping of a polymorphic collection ([collection-level polymorphism](../MqlReference/polymorphism.md#collection-level-polymorphism)):

```
[2 n][discriminator field name]
[2 subtypeCount]
subtypeCount × ( [2 n][discriminator value][4 extensionVersion][2 fieldCount][fields] )
```

The discriminator field name is not blank and names a top-level `STRING` field of the schema that is neither computed nor engine-managed and has no default. MQL names it `_type`. There are 1 to 1,024 subtypes. Each subtype's discriminator value is not blank and is unique among the subtypes without regard to case ([names](#names)). `extensionVersion` is a signed 32-bit version, 0 or more, informative only. The subtype's fields, its extension fields, are encoded like top-level fields and lay out the extension document of each row's [envelope](rows.md#polymorphic-envelopes). None of them has the name of a top-level field, compared without regard to case. The top-level fields of a schema with the mapping hold the rows' `Envelope` column: the field named exactly `Envelope`, compared byte for byte rather than without regard to case, that sets the engine-managed flag and has the type `BYTES`. A mapping without such a field is malformed, and so is one whose only field so named differs in its case, its flag or its type ([polymorphic envelopes](rows.md#polymorphic-envelopes)).

## Fields

The field count is 0 to 1,028 at every level: a result has at most 1,024 data columns, and a level may hold up to four more that present the row, such as `Meta` and `Envelope` ([engine-managed fields](rows.md#engine-managed-fields)). The top-level field count is followed by that many fields, in the order the row lays them out. Each field is:

```
[1 type][2 flags][1 extendedFlags, only when collection flag bit 3 is set][2 n][name]
[type-specific data][flag-gated sections]
```

The name is not blank and is unique within its level without regard to case ([names](#names)). A name that contains `.`, `[` or `]`, the structure of a field path, is malformed.

### Names

A name, a field's, a discriminator field's or a discriminator value, is blank when it is empty or holds only [white space](framing.md#white-space). Two names are the same without regard to case when, code point by code point, their simple uppercase mappings are equal. Each code point is replaced by its simple uppercase mapping in the Unicode Character Database (`UnicodeData.txt`), or kept when it has none, except U+0131 `ı` and U+017F `ſ`, which are always kept, and the results are compared as code points. Nothing is normalized or folded beyond that, so `ǆ`, `ǅ` and `Ǆ` are the same name, and so are `ς`, `σ` and `Σ`, while `ı` is neither `i` nor `I`, `ſ` is neither `s` nor `S`, the Kelvin sign `K` (U+212A) is not `k`, `ß` is not `SS` and `İ` is not `i`. A discriminator value selects its subtype by the same comparison ([polymorphic envelopes](rows.md#polymorphic-envelopes)).

The mappings are those of Unicode 16.0, from a table the server carries itself, so it compares names the same on every platform it runs on. A client applies Unicode 16.0's mappings whatever version its platform's tables are of. Between versions the simple uppercase mappings have only been added to, never removed or changed, so a client whose tables are of an earlier version adds the mappings 16.0 added, and one whose tables are of a later version leaves out the mappings each later version added:

| Unicode version | Code points that gained a simple uppercase mapping |
|---|---|
| 15.0, 15.1 | None. |
| 16.0 | U+019B to U+A7DC, U+0264 to U+A7CB, U+1C8A to U+1C89, U+A7CD to U+A7CC, U+A7DB to U+A7DA, and U+10D70 to U+10D85, the Garay small letters, each to the code point 0x20 below it. |
| 17.0 | U+A7CF to U+A7CE, U+A7D3 to U+A7D2, U+A7D5 to U+A7D4, and U+16EBB to U+16ED3, the Beria Erfe small letters, each to the code point 0x1B below it. |
| 18.0 | U+0277 to U+A7DD, U+027C to U+A7E2, U+AB4B to U+AB6C, U+AB4C to U+AB6D, and U+1DF41, U+1DF49, U+1DF4B, U+1DF4E, U+1DF52, U+1DF69, U+1DF6B, U+1DF6D, U+1DF6F, U+1DF73, U+1DF75, U+1DF77, U+1DF79, U+1DF7B, U+1DF7D and U+1DF7F, each to the code point below it. |

A platform's own case-insensitive comparison is rarely this one: it folds case rather than uppercasing, uses the full rather than the simple mappings, or maps U+0131 and U+017F, so a client compares names by this rule of its own.

### Type bytes

| Byte | Type | Byte | Type |
|------|------|------|------|
| `00` | `BOOL` | `09` | `INT8` |
| `01` | `INT32` | `0A` | `INT16` |
| `02` | `INT64` | `0B` | `FLOAT32` |
| `03` | `FLOAT64` | `0C` | `STRING` |
| `04` | `DECIMAL` | `0D` | `BYTES` |
| `05` | `GUID` | `0E` | `OBJECT` |
| `06` | `DATETIME` | `0F` | `ARRAY` |
| `07` | `DATEONLY` | `10` | `VECTOR` |
| `08` | `TIMEONLY` | | |

A byte above `10` is malformed. Types `00` to `0B` lie in the fixed-width region of a row and `0C` to `10` in the variable-width region ([rows](rows.md#offset-table)). An enum field has its underlying type's byte ([enums](values.md#enums)).

### Field flags

The flags word is an unsigned 16-bit little-endian value. Every bit is defined.

| Bit | Value | Name | Meaning |
|-----|-------|------|---------|
| 0 | `0x0001` | nullable | The field may be NULL. Presence itself comes from the row's null bitmap. An array's element field never sets it, at any depth and in any shape, since no element is ever NULL ([arrays](rows.md#arrays)). |
| 1 | `0x0002` | primary key | The field is the primary key. |
| 2 | `0x0004` | polymorphic | An `OBJECT` value is an [envelope](rows.md#polymorphic-envelopes). On an `ARRAY`, its elements are. |
| 3 | `0x0008` | reference | The field declares a foreign key. The reference section follows. |
| 4 | `0x0010` | discriminator | The discriminator section follows. |
| 5 | `0x0020` | subtypes | The subtypes section follows. |
| 6 | `0x0040` | enum | The field's values are members of an enum. The enum identity follows. |
| 7 | `0x0080` | auto-increment | The key is assigned by a counter (`AUTOINCREMENT`). |
| 8 | `0x0100` | engine-managed | The engine filled the field, such as `Meta` or `Envelope`. The collection does not declare it. |
| 9 | `0x0200` | pinned | Each value is a pinned reference, a key and a revision ([pinned references](rows.md#pinned-references)). This changes the field's width. On an `ARRAY` it makes the elements pins, and an array's element field sets it only where it is itself an `ARRAY`, the inner array of an array of arrays of pins. |
| 10 | `0x0400` | default | The field declares a default. The default text follows. |
| 11 | `0x0800` | computed | The field is a computed column. Its expression follows. |
| 12 | `0x1000` | sequential | The key is a generated UUIDv7 (`SEQUENTIAL`). |
| 13 | `0x2000` | match full | The reference uses `MATCH FULL`. |
| 14 | `0x4000` | named type | The field's shape comes from a named composite type. The type identity follows. |
| 15 | `0x8000` | object checks | The `OBJECT` carries `CHECK` constraints from its named type. They follow. |

A column read from a stored field keeps that field's declaration, including its flags and sections. An engine-managed column may also keep the computed expression, default, reference or pin of the field the engine filled it from, such as the extension columns of a [joined polymorphic side](rows.md#join-rows).

### Extended flags

When collection flag bit 3 is set, every field carries one more byte after its flags word.

| Bit | Value | Meaning |
|-----|-------|---------|
| 0 | `0x01` | CreatedBy marker: the field holds a row's CreatedBy attribution bytes ([CreatedBy attribution](../MqlReference/dml.md#createdby-attribution)). Only a `BYTES` field that is not pinned, declares no reference and is not computed carries it, such as `Meta.CreatedBy`. |

Bits 1 to 7 are zero. A set bit is malformed. A payload that sets collection flag bit 3 while no field sets the marker is malformed.

### Type-specific data

Right after the name comes data that only some types have:

| Type | Data |
|------|------|
| `VECTOR` | `[4 dimensions]`: signed 32-bit, 1 to 32,768. |
| `OBJECT` | `[2 fieldCount][fields]`: the object's nested fields, a level of their own. |
| `ARRAY` | One complete field, the element field, with its own type, flags, name and sections. MQL names it `Element`. An array of arrays nests one element field per level. |
| every other type | nothing |

### Flag-gated sections

After the type-specific data come the sections the flags select, each present exactly when its flag is set and always in this order:

| Order | Flag | Bytes | Meaning |
|-------|------|-------|---------|
| 1 | reference `0x0008` | `[4 targetId]`, then `[2 n][pending target name]` only when `targetId` is 0, then `[2 n][remove action]` | `targetId` is a signed 32-bit collection identity, 0 or more: the `CollectionId` of the target's row in `[Mnemic].[Collections]` ([virtual collections](../MqlReference/system-collections.md#virtual-collections)). 0 marks a pending reference, one bound to no collection identity, which names its target instead by a name that is not blank. The remove action is the empty string (the default action), `Restrict`, `Cascade` or `SetNull`, exactly so spelled. |
| 2 | enum `0x0040` | `[16 enum id]` | The enum's GUID in RFC 9562 order, never all zeros: the `Id` of its row in `[Mnemic].[Enums]`. |
| 3 | named type `0x4000` | `[16 type id]` | The named type's GUID in RFC 9562 order, never all zeros: the `Id` of its row in `[Mnemic].[Types]` ([composite types](../MqlReference/composite-types.md#composition--a-field-whose-type-is-a-composite-type)). |
| 4 | discriminator `0x0010` | `[2 n][discriminator field name]` | The base field whose text selects each value's subtype. |
| 5 | subtypes `0x0020` | `[2 count]`, then `count × ([2 n][discriminator value][2 fieldCount][fields])` | 1 to 1,024 subtypes, each a discriminator value, not blank and unique without regard to case, and its extension fields. |
| 6 | default `0x0400` | `[2 n][default text]` | The default as MQL text, not blank. |
| 7 | computed `0x0800` | `[2 n][expression text]`, `[1 storage]`, then [reference bindings](#reference-bindings) | The expression as MQL text, not blank. Storage `00` for a virtual column, `01` for a stored one, any other byte malformed. |
| 8 | object checks `0x8000` | `[2 count]`, then `count` checks, each `[2 n][name][2 n][expression text]` followed by its [reference bindings](#reference-bindings) | 1 to 256 checks. An empty name is an anonymous check, and the expression is not blank. |

A polymorphic `OBJECT` carries both a discriminator and subtypes, and its discriminator names one of its nested `STRING` fields that is neither computed nor engine-managed and has no default. No extension field has the name of a nested field. A polymorphic `ARRAY` keeps the authoritative mapping on its `OBJECT` element field, which is polymorphic. The `ARRAY` field itself sets the polymorphic flag, exactly when its element is a polymorphic `OBJECT`, and may repeat the discriminator, or the discriminator and subtypes, which then equal the element's. In an array of arrays of polymorphic objects only the innermost `ARRAY`, the one whose element is the `OBJECT`, sets the flag: an `ARRAY` whose element is another `ARRAY` never does. An `OBJECT` or `ARRAY` without the polymorphic flag carries no discriminator or subtypes, and a field of any other type carries none of the three.

### Reference bindings

A computed expression and an object check end with their reference bindings: which catalog objects the names inside the expression text refer to, so the text keeps its meaning across a rename. A client that does not evaluate the expression skips them by their length.

```
[4 length][length bytes: [1 format][4 count] count × binding]
binding: [4 pathLength][path][1 kind][4 collectionId][16 definitionId][member, kind 6 only]
member:  [4 memberLength][member value]
```

| Field | Meaning |
|-------|---------|
| `length` | Signed 32-bit, at least 5. The bytes that follow it hold exactly the bindings. |
| `format` | `01`. |
| `count` | Signed 32-bit, 0 to 4,096. |
| `path` | 1 to 4,096 bytes of strict UTF-8, starting with `$`: the place in the expression the binding belongs to. The paths of one set are distinct. |
| `kind` | `01` collection, `02` enum, `03` named type, `04` view, `05` materialized view or `06` enum member. Any other byte is malformed. |
| `collectionId` | Signed 32-bit: above 0 for a collection, 0 for every other kind. |
| `definitionId` | A GUID in RFC 9562 order: all zeros for a collection, never all zeros for every other kind. |
| `member` | Only for an enum member: 1 to 1,024 bytes of strict UTF-8, the member's canonical value. |

## Read sources

When collection flag bit 2 is set, a section follows the top-level fields that says which reads of the statement each column's values came from ([read sources](../MqlReference/read-sources.md)). It is present only when the request asked for it ([ExecuteMql](requests.md#executemql)). A client decides by the flag, not by what it asked. Its counts and indices are unsigned 16-bit:

```
[2 readCount]  readCount × read
[2 entryCount] entryCount × entry
read:  [1 mode][4 collectionId][instants][path validFrom][path validTo]
entry: [path][1 kind][2 read] for a Row entry, or [path][1 kind][2 count][count × 2 read] for a Computed entry
path:  [1 depth][depth × 2 ordinal]
```

| Field | Meaning |
|-------|---------|
| `mode` | `00` Current, `01` AsOf, `02` Range, `03` LastPer, `04` PerRow or `05` Unknown ([modes](../MqlReference/read-sources.md#modes)). Any other byte is malformed. |
| `collectionId` | Signed 32-bit, 0 or more: the stored collection read, or 0 for a relation that is no stored collection. |
| instants | `[8 at]` for AsOf, `[8 from][8 to]` for Range and LastPer, with `from` before `to`, and nothing for the other modes. Each is a signed 64-bit count of UTC ticks from 0 to 3,155,378,975,999,999,999 ([date and time](values.md#date-and-time)). |
| `validFrom`, `validTo` | Where the read's `Meta.ValidFrom` and `Meta.ValidTo` lie in each row, as paths that end at a `DATETIME` field. Depth 0 when the row does not carry them ([version paths](../MqlReference/read-sources.md#version-paths)). |
| entry `path` | The place in the rows the entry describes, at least one ordinal deep ([entries](../MqlReference/read-sources.md#entries)). |
| `kind` | `00` Row: the values passed unchanged from one row of one read, named by one read index. `01` Computed: they were computed from rows of their reads, named by a count of at least 1 and that many read indices in strictly ascending order. Any other byte is malformed. |
| `depth`, `ordinal` | A path of 0 to 33 ordinals, depth 0 meaning absent. The first ordinal indexes the top-level fields, each further one the nested fields of the `OBJECT` the ordinal before it named. An ordinal is 0 to 1,027 and must name a field of its level, and a path passes only through `OBJECT` fields. |

The section is canonical, and any other form is malformed:

- The entries are in strictly ascending order of their paths, compared ordinal by ordinal.
- No entry's path is a prefix of another's.
- Every read is named by some entry, and the reads are numbered in the order the entries first name them.
- A read index is below the read count.
- No two reads hold the same values in every field.

## What a client must read

The encoding has no lengths that let a client jump over a field, so a client must parse every section of every field to keep its place, even one whose meaning it ignores. To lay out rows it needs only the collection flags, the polymorphic mapping, each field's type, the polymorphic and pinned flags, its name, its type-specific data, its discriminator and its subtypes. The rest describes the declaration and may be ignored: nullability, the primary-key, auto-increment, sequential and engine-managed flags, the reference section and match full, the enum and named-type identities, the default, the computed expression and its bindings, the object checks, the CreatedBy marker and the read sources. The read sources come last, so a client that does not use them may stop after the top-level fields.

## Limits

| Item | Limit |
|------|-------|
| Fields in one level | 0 to 1,028 |
| Nesting depth | Top-level fields and the extension fields of the [polymorphic mapping](#polymorphic-mapping) are at depth 0. The nested fields of an `OBJECT`, the element field of an `ARRAY` and the extension fields of a field's subtypes are one deeper than their owner. A result schema reaches at most depth 32, so a joined row can nest each relation's 16 levels beneath one level per join ([JOIN](../MqlReference/joins.md#join)). |
| Subtypes of one mapping | 1 to 1,024 |
| Object checks of one field | 1 to 256 |
| A short string | 32,767 bytes |
| `VECTOR` dimensions | 1 to 32,768 |
| Reference bindings of one set | 4,096 bindings, a path of at most 4,096 bytes and a member of at most 1,024 bytes |
| Read sources | 65,535 reads and 65,535 entries, and a path of at most 33 ordinals, each at most 1,027 |

The whole frame also fits the frame size limit ([frame size limits](framing.md#frame-size-limits)).

## Malformed schemas

The server never sends a schema that breaks a rule on this page. A payload is malformed when, besides a value outside a range the tables above give, any of these holds ([malformed frames](framing.md#malformed-frames)):

- It is cut short, or bytes follow its last section.
- A field name or a discriminator value is blank or repeats one of its level, or a subtype list, without regard to case ([names](#names)).
- A field name contains `.`, `[` or `]`.
- A short string is not strict UTF-8.
- An array's element field sets the nullable flag, or, when it is not an `ARRAY`, the pinned flag.
- An `ARRAY` whose element is an `ARRAY` sets the polymorphic flag.
- A polymorphic mapping comes without the top-level `Envelope` column, the engine-managed `BYTES` field of exactly that name.
- A primary key is nullable, computed, engine-managed, pinned, declares a default, or is not `INT8`, `INT16`, `INT32`, `INT64`, `GUID`, `STRING` or `BYTES`.
- Auto-increment is on a field that is not an `INT32` or `INT64` primary key, sequential is on a field that is not a `GUID` primary key, or a field sets both.
- A computed field declares a default, a pin or a reference.
- A pinned field declares a default, or a pinned reference uses the remove action `Cascade`.
- `SetNull` is on a field that is not nullable, or match full is set without a reference.
- A pinned or reference field has a key type, or for an `ARRAY` an element type, other than `INT8`, `INT16`, `INT32`, `INT64`, `GUID`, `STRING` or `BYTES`.
- An enum identity is on a field whose type is not `INT8`, `INT16`, `INT32`, `INT64` or `GUID`, or with a named-type identity.
- A named-type identity or object checks are on a field that is not an `OBJECT`.
- The CreatedBy marker is on a field other than an unpinned `BYTES` field without a reference or a computed expression.
- A polymorphic mapping, of the collection or of a field, breaks the rules of [polymorphic mapping](#polymorphic-mapping) or [flag-gated sections](#flag-gated-sections).
- The read sources do not fit the schema they follow.

## Worked example

The rows of the [row example](rows.md#worked-example) have this schema. It is, for example, the result schema of `FROM [App].[Tasks] SELECT [Id], [Note], [Owner], [Scores]` for a collection declared `[Id] INT32 PRIMARY KEY, [Note] STRING NULLABLE, [Owner] GUID NOT NULL, [Scores] ARRAY INT32 NOT NULL` at schema version 1. The 59 bytes are:

```
FF 01 01 00 00 00 00 00 04 00
01 02 00 02 00 49 64
0C 01 00 04 00 4E 6F 74 65
05 00 00 05 00 4F 77 6E 65 72
0F 00 00 06 00 53 63 6F 72 65 73
   01 00 00 07 00 45 6C 65 6D 65 6E 74
```

| Bytes | Field | Meaning |
|-------|-------|---------|
| `FF 01` | magic, format version | Format 1. |
| `01 00 00 00` | schema version | 1. |
| `00 00` | collection flags | No mapping, no read sources, no extended-flags byte. |
| `04 00` | field count | Four top-level fields. |
| `01` `02 00` `02 00 49 64` | `[Id]` | Type `INT32`, flags `0x0002` primary key, name `Id`. |
| `0C` `01 00` `04 00 4E 6F 74 65` | `[Note]` | Type `STRING`, flags `0x0001` nullable, name `Note`. |
| `05` `00 00` `05 00 4F 77 6E 65 72` | `[Owner]` | Type `GUID`, no flags, name `Owner`. |
| `0F` `00 00` `06 00 53 63 6F 72 65 73` | `[Scores]` | Type `ARRAY`, no flags, name `Scores`. The element field follows as its type-specific data. |
| `01` `00 00` `07 00 45 6C 65 6D 65 6E 74` | element of `[Scores]` | Type `INT32`, no flags, name `Element`. |

`Meta.CreatedBy` carries the CreatedBy marker, so a result that also carries `Meta` sets collection flag bit 3. Every field then has an extended-flags byte after its flags. `[Id]` becomes `01 02 00 00 02 00 49 64`, and the `Meta` field begins `0E 00 01 00 04 00 4D 65 74 61 07 00` (type `OBJECT`, flags `0x0100` engine-managed, extended `00`, name `Meta`, seven nested fields). Its `CreatedBy` field is `0D 01 00 01 09 00 43 72 65 61 74 65 64 42 79` (type `BYTES`, nullable, extended `0x01` CreatedBy).
