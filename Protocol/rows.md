# Rows

This page says how one row of a query result is laid out as bytes, so a client can read every column of every row the server sends. Each [row frame](requests.md#row-frame) carries one row after its 4-byte request id, and the row's bytes, called a row document, run to the end of the frame. A row has no description of its own: a client reads it with the [result schema](result-schema.md) that the [result schema frame](requests.md#result-schema-frame) of the same request carried before the rows. The bytes of each value type are in [values](values.md).

A document is laid out over one list of fields, a level of the schema: the top-level fields for the row itself, the nested fields for a nested `OBJECT`, and so on down. Every document has the same four parts, in this order:

```
[null bitmap][offset table][fixed-width region][variable-width region]
```

Every field of the level has its place in this layout, whatever its flags say: a computed column, an engine-managed column such as `Meta` and a nullable column all take a slot, in the order the schema lists them. A level with no fields is an empty document of zero bytes.

## Null bitmap

The null bitmap has one bit per field of the level, in schema order, padded to whole bytes: `ceil(fieldCount / 8)` bytes. Field *i* is bit `i mod 8` of byte `i div 8`, where bit 0 is the least significant bit of the byte. A set bit means the field is NULL, and a clear bit means it is present. The server writes the padding bits above the last field as zero, and a client ignores them.

The bitmap alone says whether a field is present: a client must read presence from it and not from the field's nullable flag. A field below a NULL `OBJECT` has no bytes at all, as its parent has none.

## Offset table

The offset table has one entry for each variable-width field of the level, in schema order, and none for a fixed-width field. An entry is a signed 32-bit little-endian integer: the offset of the field's first byte, counted from the first byte of this document's null bitmap. In a nested document the offsets count from the start of that nested document.

| Field type | Region |
|------------|--------|
| `BOOL`, `INT8`, `INT16`, `INT32`, `INT64`, `FLOAT32`, `FLOAT64`, `DECIMAL`, `GUID`, `DATETIME`, `DATEONLY`, `TIMEONLY` | fixed-width region, no offset entry |
| `STRING`, `BYTES`, `VECTOR`, `OBJECT`, `ARRAY` | variable-width region, one offset entry |

The first entry is always the offset right after the fixed-width region: `bitmapSize + 4 × variableFieldCount + fixedRegionSize`. Each entry is at least the one before it and at most the document's length. A variable field's length is the next entry minus its own entry, and the last variable field runs to the end of the document. A NULL variable field keeps its entry and is zero bytes long, so its entry equals the next field's, or the document's length for the last field. A NULL variable field of any other length is malformed.

## Fixed-width region

The fixed-width region holds every fixed-width field of the level in schema order, back to back, each in the width its type has ([values](values.md)):

| Type | Width in bytes |
|---|---|
| `BOOL`, `INT8` | 1 |
| `INT16` | 2 |
| `INT32`, `FLOAT32`, `DATEONLY` | 4 |
| `INT64`, `FLOAT64`, `TIMEONLY` | 8 |
| `DATETIME` | 10 |
| `DECIMAL`, `GUID` | 16 |

A pinned reference with one of these key types is 8 bytes wider ([pinned references](#pinned-references)).

A NULL fixed-width field keeps its slot and its width, and every byte of the slot is zero. A NULL slot holding any other byte is malformed. A client must not read a value from it.

## Variable-width region

The variable-width region follows the fixed-width region and holds the payload of each present variable-width field in schema order, back to back, each starting at its offset entry. A document without variable-width fields ends exactly where its fixed-width region ends. Each field's payload is:

| Type | Payload |
|------|---------|
| `STRING` | `[4 n][n bytes UTF-8]`, where `n` is the field's length minus 4 ([STRING](values.md#string)). The empty string is the 4 bytes `00 00 00 00`. |
| `BYTES` | The raw bytes, the whole field. Zero length is the present empty value ([BYTES](values.md#bytes)). |
| `VECTOR(n)` | Exactly `4 × n` bytes of finite binary32 components ([VECTOR](values.md#vector)). |
| `OBJECT` | A nested document, laid out over the object's nested fields as this page describes. A polymorphic object is a [polymorphic envelope](#polymorphic-envelopes) instead. An object with no nested fields is the present empty object, zero bytes long. |
| `ARRAY` | `[4 count]` followed by the elements ([arrays](#arrays)). |
| A pinned `STRING` or `BYTES` key | `[4 n][n bytes key][8 revision]` ([pinned references](#pinned-references)). |

Only `BYTES` and a non-polymorphic `OBJECT` with no nested fields have a present payload of zero bytes. A present field of any other variable type always holds at least its prefix.

## Arrays

An `ARRAY` payload is a signed 32-bit element count, 0 or more, followed by exactly that many elements of the array's element field, and nothing after the last one. An array has no null bitmap of its own: no element is ever NULL, and its element field is never nullable ([field flags](result-schema.md#field-flags)). The empty array is `00 00 00 00`. Each element is framed by the element field's type:

| Element type | Each element |
|--------------|--------------|
| A fixed-width type | Its value in its type's width, with no frame: the payload is exactly `4 + count × width` bytes. |
| `STRING` | `[4 n][n bytes UTF-8]` |
| `BYTES` | `[4 n][n bytes]` |
| `OBJECT` | `[4 n][n bytes]`: a nested document over the element's nested fields, or a [polymorphic envelope](#polymorphic-envelopes) when the element is polymorphic. |
| `ARRAY` | `[4 n][n bytes]`: an array payload of the inner element field, framed the same way. |
| `VECTOR(d)` | `[4 n][n bytes]` with `n = 4 × d`. MQL declares no `ARRAY` of `VECTOR`, and this element occurs in a computed result such as `COLLECT_ARRAY` over a vector ([output types](../MqlReference/aggregation.md#output-types)). |

Each `n` is a signed 32-bit length, 0 or more, that must fit within the remaining payload. An array of arrays declares one `ARRAY` element field per level ([field types](../MqlReference/ddl.md#field-types)), and each level is a complete array payload inside its parent's element frame. An `ARRAY` that the result schema marks pinned frames its elements as pins instead ([pinned references](#pinned-references)). The pinned flag sits on the `ARRAY` whose elements are the pins, and its element field, which names the pins' key type, never carries it. In an array of arrays of pins that `ARRAY` is the innermost one, itself an element field. Each array above it is not pinned and frames its elements as `[4 n][n bytes]` like any `ARRAY` element, the innermost level's bytes being a pinned array.

## Worked example

A result has four columns, as its [result schema](result-schema.md#worked-example) declares them: `[Id]` `INT32`, the primary key, `[Note]` `STRING`, nullable, `[Owner]` `GUID` and `[Scores]` `ARRAY INT32`. `[Id]` and `[Owner]` are fixed-width, `[Note]` and `[Scores]` variable-width, so the layout is a 1-byte null bitmap, an 8-byte offset table, a 20-byte fixed-width region (`[Id]` then `[Owner]`) and the variable-width region from offset 29 (`0x1D`).

The row `[Id]: 7, [Note]: 'hi', [Owner]: '0192f0c4-7a3e-7b21-9c4d-5e6f708192a3', [Scores]: [10, -1]` is 47 bytes:

```
00
1D 00 00 00  23 00 00 00
07 00 00 00
01 92 F0 C4 7A 3E 7B 21 9C 4D 5E 6F 70 81 92 A3
02 00 00 00 68 69
02 00 00 00 0A 00 00 00 FF FF FF FF
```

| Bytes | Field | Meaning |
|-------|-------|---------|
| 0 | null bitmap | `00`: all four fields present. |
| 1–4 | offset of `[Note]` | 29: the first offset is always the end of the fixed-width region (1 + 8 + 20). |
| 5–8 | offset of `[Scores]` | 35 (`0x23`), so `[Note]` is 35 − 29 = 6 bytes long. |
| 9–12 | `[Id]` | `INT32` 7. |
| 13–28 | `[Owner]` | The GUID's 16 bytes in RFC 9562 order. |
| 29–34 | `[Note]` | Length 2, then `68 69`, the UTF-8 of `hi`. |
| 35–46 | `[Scores]` | Count 2, then `INT32` 10 and `INT32` −1, packed. The last field runs to the end of the document, 47 − 35 = 12 bytes. |

The row `[Id]: 8, [Note]: NULL, [Owner]: (the same GUID), [Scores]: []` is 33 bytes:

```
02
1D 00 00 00  1D 00 00 00
08 00 00 00
01 92 F0 C4 7A 3E 7B 21 9C 4D 5E 6F 70 81 92 A3
00 00 00 00
```

The bitmap `02` sets bit 1, field `[Note]`, which is NULL: its offset entry stays and equals the next one, so it is zero bytes long. `[Scores]` is the empty array, its count `00 00 00 00`.

## Polymorphic envelopes

A polymorphic value, one that holds one of several subtypes, travels as an envelope ([polymorphism](../MqlReference/polymorphism.md#field-level-polymorphism-polymorphic-sub-documents)):

```
[4 baseLength][baseLength bytes base document][extension document]
```

| Bytes | Field | Meaning |
|-------|-------|---------|
| 0–3 | `baseLength` | Signed 32-bit, at least 1 and at most the bytes that follow it. |
| 4 to `3 + baseLength` | base document | A document over the base fields, which include the discriminator. |
| the rest | extension document | A document over the extension fields of the subtype the discriminator names. It runs to the end of the envelope. |

The discriminator is the `STRING` field among the base fields that the schema names for the value ([flag-gated sections](result-schema.md#flag-gated-sections)). MQL names it `_type`, and the schema, not the name, says which field it is. Its text selects the subtype whose discriminator value equals it without regard to case, by the comparison [names](result-schema.md#names) use. That subtype's extension fields lay out the extension document. The extension is empty exactly when that subtype has no extension fields. For a subtype with extension fields it is always a document over every one the schema gives it, whatever path the rows took and however long ago the value was written. So an empty extension for such a subtype, or a non-empty one for a subtype without, is malformed.

A field of that document is NULL when the value holds nothing for it. A field its subtype declares `NOT NULL` holds a value in every document, including one written before the field was added. The statement that adds a field to a subtype gives every stored value of it the field's default, and it is refused for a `NOT NULL` field without one while such a value exists ([ALTER COLLECTION](../MqlReference/ddl.md#alter-collection)).

Where the envelope sits depends on the place:

- **A polymorphic `OBJECT` field** (it sets the polymorphic flag and carries a discriminator and subtypes in the [result schema](result-schema.md#flag-gated-sections)): the field's payload is the envelope, its base fields the object's nested fields.
- **The elements of a polymorphic `ARRAY`**: each element frame `[4 n][n bytes]` holds an envelope over the element field's nested fields and subtypes.
- **A row of a polymorphic collection** (the result schema carries a [polymorphic mapping](result-schema.md#polymorphic-mapping)): the row itself is an ordinary document whose top-level fields are the base fields, then `Meta`, then the engine-managed `BYTES` column `Envelope`, which holds the stored envelope of the row and is never NULL. A result carries the mapping only when its rows are these rows, as a query of the collection without `SELECT` or with a plain `SELECT *` gives them, also through a view, a derived table or a `WITH` relation that passes them on unchanged ([collection-level polymorphism](../MqlReference/polymorphism.md#collection-level-polymorphism)). So a result with the mapping always has the `Envelope` column, and one without it is malformed. Any other projection carries no mapping, and an `Envelope` it names is opaque `BYTES`.

  The row's own columns are authoritative. The envelope's base document is laid out over the top-level fields that do not set the engine-managed flag and repeats the row's value of each of them byte for byte, and its extension document is laid out over the extension schema of the subtype the discriminator names. A row whose base document disagrees with its own columns in any field, including a field's presence, is malformed. A client reads the base fields, the discriminator among them, from the row's own columns, skips `baseLength` bytes of the envelope and reads the extension document.

## Pinned references

A pinned reference holds a key and the revision of the document it was written against ([pinned references](../MqlReference/ddl.md#pinned-references-pinned-references)). The result schema marks a pinned field with the pinned flag ([field flags](result-schema.md#field-flags)), on the scalar field or on the `ARRAY` whose elements are the pins, whether or not the field also declares a reference. The flag changes the field's width, so a client must honour it. An array's element field carries the flag only where it is that `ARRAY`, the innermost array of an array of arrays of pins. An element field that is not an `ARRAY` never carries it, and under a pinned `ARRAY` it names the pins' key type. The revision is a signed 64-bit integer, 0 or more.

| Key type | Region | Bytes |
|----------|--------|-------|
| `INT8`, `INT16`, `INT32`, `INT64`, `GUID` | fixed-width region | `[key in its width][8 revision]`: 9, 10, 12, 16 or 24 bytes. |
| `STRING`, `BYTES` | variable-width region | `[4 n][n bytes key][8 revision]`: exactly `12 + n` bytes. The key may be empty. |

A pinned `ARRAY` is `[4 count]` followed by `count` pins in the frame of its element field's key type, back to back, with no element length before each one. Its payload ends with the last pin. A `STRING` key is strict UTF-8.

An array of arrays of pins is an `ARRAY` whose element field is a pinned `ARRAY`, so each of its elements is `[4 n][n bytes]` holding one pinned array ([arrays](#arrays)). MQL declares no such field, since its key would be an array ([pinned references](../MqlReference/ddl.md#pinned-references-pinned-references)). A server sends one only as a value a query computes:

- `COLLECT_ARRAY` over a pinned array, which collects each array whole ([supported aggregates](../MqlReference/aggregation.md#supported-aggregates));
- a wildcard `REPLACE` that makes a complete pinned array each element of an array, as `SELECT * REPLACE ([Pins] AS [Groups][])` does ([wildcard projection](../MqlReference/queries.md#wildcard-projection-exclude-replace-and-rename)).

## Engine-managed fields

Some columns of a row are not declared by the collection but added by the engine. The result schema marks them with the engine-managed flag ([field flags](result-schema.md#field-flags)). Their bytes follow the rules of their types like any other column.

### Meta

A query without `SELECT` and a `SELECT *` give each row of a stored collection an `OBJECT` column named `Meta` after the declared fields, and an explicit `SELECT` list carries it where it names `[Meta]` ([Meta fields](../MqlReference/system-collections.md#meta-fields)). It is engine-managed and never NULL, and its nested fields are declared in this order:

| Field | Type | Present |
|-------|------|---------|
| `ValidFrom` | `DATETIME` | NULL on a collection that is not temporal |
| `ValidTo` | `DATETIME` | NULL for the current version |
| `Revision` | `INT64` | always |
| `CreatedBy` | `BYTES` | NULL when the version has no attribution. It carries the CreatedBy marker ([extended flags](result-schema.md#extended-flags)). |
| `Sealed` | `BOOL` | always |
| `CreatedAt` | `DATETIME` | always |
| `SchemaVersion` | `INT32` | always |

Laid out as any object, the `Meta` document is a 1-byte null bitmap (bit 0 `ValidFrom`, bit 1 `ValidTo`, bit 3 `CreatedBy`), a 4-byte offset table for `CreatedBy`, the fixed-width fields at offsets 5 (`ValidFrom`), 15 (`ValidTo`), 25 (`Revision`), 33 (`Sealed`), 34 (`CreatedAt`) and 44 (`SchemaVersion`), and the `CreatedBy` bytes from offset 48. Its `DATETIME` values carry offset 0. A client must still read `Meta` by the declaration the result schema gives it, as it reads any other object.

### Envelope

The `Envelope` column of a polymorphic collection's rows is an engine-managed `BYTES` column holding the row's stored [polymorphic envelope](#polymorphic-envelopes). A client finds it by all three: the exact name `Envelope`, compared byte for byte, the engine-managed flag and the type `BYTES` ([polymorphic mapping](result-schema.md#polymorphic-mapping)).

### Discriminator

The discriminator of a polymorphic collection, `_type` in MQL, is an ordinary stored `STRING` base field, not engine-managed, and the [polymorphic mapping](result-schema.md#polymorphic-mapping) of the result schema names it.

## Join rows

A `JOIN` without a flat `SELECT` gives each row two top-level `OBJECT` columns, `outer` and `inner` ([JOIN](../MqlReference/joins.md#join)). `outer` holds the row of the relation before the join and is never NULL. `inner` holds the joined relation's row and is nullable, NULL for an outer row a `LEFT JOIN` found no match for. Each holds that relation's own row as a nested document. Each further `JOIN` nests the row so far under its own `outer`, so after two joins the `FROM` relation's fields are at `outer.outer`. A join tree the planner reorders presents the nesting of the plan it chose. A joined side of a polymorphic relation holds its base fields, then one nullable engine-managed column for each extension field its subtypes declare with one type (NULL in a row whose subtype lacks it), then its `Envelope` column. A `SELECT` of aliased columns gives a flat row instead, whose shape does not depend on the plan. Either way the result schema describes the exact nesting, and a client reads it as it reads any other row.

## Malformed rows

A row is malformed when any of these holds. The server never sends one, and a client must not use a value from it ([malformed frames](framing.md#malformed-frames)):

- The document is shorter than its null bitmap, offset table and fixed-width region together.
- The level has no variable-width field and the document is longer than those three parts.
- The first offset entry is not the end of the fixed-width region, an entry is less than the one before it, or an entry is beyond the end of the document.
- A NULL field holds bytes: a fixed-width slot with a byte other than zero, or a variable-width field longer than zero bytes.
- A present field's bytes break its type's rules ([values](values.md)):
  - a `BOOL` other than `00` or `01`;
  - a `DECIMAL` with a reserved flag bit or a scale above 28;
  - a `DATETIME`, `DATEONLY` or `TIMEONLY` outside its range;
  - a `STRING` shorter than 4 bytes, whose length is negative or differs from its payload, or whose text is not strict UTF-8;
  - a `VECTOR` not exactly `4 × n` bytes long or with a component that is NaN or infinite.
- A present field has a zero-length payload and is neither `BYTES` nor a non-polymorphic `OBJECT` without nested fields.
- A nested `OBJECT` document breaks any rule on this list.
- An array payload is shorter than 4 bytes, or its count is negative, or a fixed-width array's length is not `4 + count × width`.
- An element length is negative or runs past the payload, or bytes follow the last element.
- A pin's key length is negative or runs past its frame, its revision is negative, its `STRING` key is not strict UTF-8, or bytes follow the pin or the last pin of a pinned array.
- An envelope is shorter than 4 bytes, or its `baseLength` is below 1 or runs past the envelope.
- An envelope's base or extension document breaks a rule on this list, or its discriminator is NULL or names none of the subtypes.
- An envelope's extension is empty for a subtype with extension fields, or not empty for a subtype without.
- A row of a polymorphic collection has a NULL `Envelope`, or its envelope's base document differs from the row's own base columns.
