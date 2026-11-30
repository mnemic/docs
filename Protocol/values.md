# Values

This page says how each kind of value Mnemic stores, such as a number, a piece of text, a date or a UUID, is written as bytes on the wire, so a client can turn those bytes into its own language's values and back without losing anything. The same value bytes appear in three places: in the [row documents](rows.md) of a query result, in the parameters a client sends with a statement ([parameter tags](#parameter-tags)), and in the typed keys of [change notifications](push.md#change-notifications). Where a value is written differently in a parameter than in a row, the section for its type says so.

Byte layouts use the manual's bracket notation: `[4 count]` is a 4-byte field, every multi-byte integer is little-endian unless the text says otherwise, and `[n bytes]` is a run of bytes whose length an earlier field gives ([notation](framing.md#notation), [integers and byte order](framing.md#integers-and-byte-order)). The MQL meaning of each type, such as how values compare and which literals write them, is in the [field types](../MqlReference/ddl.md#field-types) of the MQL reference. The number each type has in a result schema is in [type bytes](result-schema.md#type-bytes).

| Type | Width in a row | Region of a row | Parameter tag |
|------|----------------|-----------------|---------------|
| `BOOL` | 1 | fixed | 5 |
| `INT8` | 1 | fixed | 12 |
| `INT16` | 2 | fixed | 13 |
| `INT32` | 4 | fixed | 2 |
| `INT64` | 8 | fixed | 3 |
| `FLOAT32` | 4 | fixed | none, see [Floating point](#floating-point) |
| `FLOAT64` | 8 | fixed | 4 |
| `DECIMAL` | 16 | fixed | 11 |
| `GUID` | 16 | fixed | 6 |
| `DATETIME` | 10 | fixed | 7 |
| `DATEONLY` | 4 | fixed | 9 |
| `TIMEONLY` | 8 | fixed | 10 |
| `STRING` | variable | variable | 1 |
| `BYTES` | variable | variable | 8 |
| `VECTOR(n)` | `4 × n` | variable | 14 |
| `OBJECT` | variable | variable | none, see [Parameter tags](#parameter-tags) |
| `ARRAY` | variable | variable | none, see [Parameter tags](#parameter-tags) |

A `VECTOR` value has a width its schema fixes, yet it sits in the variable region of a row, with an offset table entry like a `STRING` ([rows](rows.md#variable-width-region)). A pinned reference adds an 8-byte revision to its key, so a pinned fixed-width key takes a fixed slot 8 bytes wider than its type ([pinned references](rows.md#pinned-references)).

## Integers

`INT8`, `INT16`, `INT32` and `INT64` are signed two's-complement integers of 1, 2, 4 and 8 bytes, little-endian. Every bit pattern is a valid value, so the ranges are the full signed ranges: −128 to 127, −32,768 to 32,767, −2,147,483,648 to 2,147,483,647, and −9,223,372,036,854,775,808 to 9,223,372,036,854,775,807.

| Type | Value | Bytes |
|------|-------|-------|
| `INT8` | −1 | `FF` |
| `INT16` | 300 | `2C 01` |
| `INT32` | 7 | `07 00 00 00` |
| `INT64` | −2 | `FE FF FF FF FF FF FF FF` |

A client whose native number cannot hold every `INT64` exactly, such as a 64-bit float with a 53-bit significand, must decode `INT64` into an exact integer type (a big integer) and must not round it. MQL has no unsigned integer types. A client that binds an unsigned value sends it in a signed tag whose range holds it (every 32-bit unsigned value fits `INT64`), or as a `DECIMAL` (tag 11) when it is a 64-bit unsigned value above the `INT64` range. Such a `DECIMAL` binds every place an `INT64` does when it is a whole number in that place's range ([coercion edge cases](../MqlReference/parameters.md#coercion-edge-cases)). Integer arithmetic comes back as `INT64` ([numeric promotion](../MqlReference/queries.md#numeric-promotion)), and so do counts and sums of integers ([output types](../MqlReference/aggregation.md#output-types)).

## Floating point

`FLOAT32` is an IEEE 754 binary32 value in 4 bytes and `FLOAT64` an IEEE 754 binary64 value in 8 bytes, both little-endian. The bytes are the value's bits exactly, so a client decodes them by reinterpreting the bits, never by parsing text.

| Type | Value | Bytes |
|------|-------|-------|
| `FLOAT64` | 1.5 | `00 00 00 00 00 00 F8 3F` |
| `FLOAT32` | 1.5 | `00 00 C0 3F` |
| `FLOAT64` | −0.0 | `00 00 00 00 00 00 00 80` |
| `FLOAT64` | +∞ | `00 00 00 00 00 00 F0 7F` |
| `FLOAT64` | a NaN | `00 00 00 00 00 00 F8 7F` |

- **NaN** travels as any IEEE NaN bit pattern, quiet or signalling, with any sign and payload. A client must accept every NaN pattern in a row. MQL treats every NaN as one value that sorts above +∞ ([coercion edge cases](../MqlReference/parameters.md#coercion-edge-cases)).
- **Infinities** travel as the IEEE infinities. `FLOAT32` and `FLOAT64` fields hold NaN and both infinities, and a `VECTOR` component never does ([VECTOR](#vector)).
- **Negative zero** travels as its own bits, the sign bit set. A client must keep it if its float type can. MQL compares it equal to +0.0 and groups the two together ([comparison value notes](../MqlReference/queries.md#comparison-value-notes)).

No parameter tag carries a `FLOAT32`. A client that binds a `FLOAT32` value sends tag 4 with the `FLOAT64` that holds exactly the same number: every `FLOAT32` value, including NaN and the infinities, has an exact `FLOAT64`, so a field of type `FLOAT32` receives the value the client held. For example, the `FLOAT32` nearest 0.1 is sent as the `FLOAT64` 0.10000000149011612, `00 00 00 A0 99 99 B9 3F`. MQL types such a parameter as `FLOAT64` wherever the parameter's own type matters ([supported parameter types](../MqlReference/parameters.md#supported-parameter-types)).

## DECIMAL

A `DECIMAL` is an exact decimal number in 16 bytes: a 96-bit unsigned integer, called the mantissa, and a flags word that holds the scale and the sign.

| Bytes | Field | Meaning |
|-------|-------|---------|
| 0–3 | `lo` | Bits 0–31 of the mantissa, unsigned 32-bit little-endian. |
| 4–7 | `mid` | Bits 32–63 of the mantissa, unsigned 32-bit little-endian. |
| 8–11 | `hi` | Bits 64–95 of the mantissa, unsigned 32-bit little-endian. |
| 12–15 | `flags` | Unsigned 32-bit little-endian: bits 16–23 the scale, bit 31 the sign, every other bit zero. |

The value is `(−1)^sign × mantissa ÷ 10^scale`, with `mantissa = hi × 2^64 + mid × 2^32 + lo`, from 0 to 2^96 − 1 (79,228,162,514,264,337,593,543,950,335). The scale is 0 to 28. Bits 0–15 and bits 24–30 of the flags word must be zero. A set reserved bit, or a scale above 28, makes a row malformed and a parameter frame malformed. A zero mantissa with the sign bit set is valid: it is a negative zero, which MQL compares equal to zero and the server keeps as it was written, so a `-0.00` stored comes back with its sign bit set. A client keeps the sign of a zero if its decimal type can.

The scale is part of the value's bytes: `1.0` is mantissa 10 at scale 1 and `1.00` is mantissa 100 at scale 2, and the server keeps the scale a value was written with, so the two travel as different bytes. MQL compares them equal and groups them together, while their text keeps the scale ([document literals](../MqlReference/document-literals.md), [comparison value notes](../MqlReference/queries.md#comparison-value-notes)). A client must keep the scale it reads if its decimal type can hold one.

| Value | Bytes |
|-------|-------|
| `1.0` | `0A 00 00 00` `00 00 00 00` `00 00 00 00` `00 00 01 00` |
| `1.00` | `64 00 00 00` `00 00 00 00` `00 00 00 00` `00 00 02 00` |
| `-12.345` | `39 30 00 00` `00 00 00 00` `00 00 00 00` `00 00 03 80` |

To read a `DECIMAL` into an exact decimal type (an unscaled big integer with a scale, such as Java's `BigDecimal`, Python's `Decimal` or a Go big-decimal), a client assembles the mantissa from `hi`, `mid` and `lo`, negates it when bit 31 is set, and sets its scale to bits 16–23. To write one, a client takes its value's unscaled integer and scale as they are, keeping trailing zeros. The value has a `DECIMAL` encoding only when the scale is at most 28 and the absolute unscaled integer is below 2^96. A client must refuse a value outside that range, or round it explicitly, before it sends the value. It must never send bytes outside the rules above. A client must not convert a `DECIMAL` through a binary float, which changes most decimal values.

## BOOL

A `BOOL` is one byte: `00` is false and `01` is true. Any other byte makes a row malformed and a parameter frame malformed.

## GUID

A `GUID` is the 16 bytes of an RFC 9562 UUID in network byte order: each field most significant byte first, so byte *i* is the *i*-th pair of hexadecimal digits of its canonical text. The same 16 bytes appear everywhere a GUID travels: in rows, primary keys, parameters (tag 6), change-notification keys, and the enum and named-type identities of a [result schema](result-schema.md#flag-gated-sections). A client reads them with its language's standard UUID-from-bytes constructor in big-endian (network) order, with no byte swapping.

The canonical text is 36 lowercase characters, the 32 hexadecimal digits in groups of 8, 4, 4, 4 and 12 separated by hyphens, the form the server prints. MQL also reads other spellings of the same value ([document literals](../MqlReference/document-literals.md)). Every 16-byte pattern is a valid value, including the all-zero GUID.

| Text | Bytes |
|------|-------|
| `0192f0c4-7a3e-7b21-9c4d-5e6f708192a3` | `01 92 F0 C4 7A 3E 7B 21 9C 4D 5E 6F 70 81 92 A3` |

A `SEQUENTIAL` primary key holds UUIDv7 values, whose leading timestamp makes these bytes order as the values do ([`SEQUENTIAL`](../MqlReference/ddl.md#sequential--timestamp-local-guid-keys)).

## Date and time

Every time value counts ticks of 100 nanoseconds in the proleptic Gregorian calendar, with no leap seconds. Tick 0 is midnight at the start of 0001-01-01.

`DATETIME` is an instant and the UTC offset it was written with, in 10 bytes:

| Bytes | Field | Meaning |
|-------|-------|---------|
| 0–7 | `utcTicks` | Signed 64-bit: the instant, in ticks since 0001-01-01T00:00:00Z. |
| 8–9 | `offsetMinutes` | Signed 16-bit: the offset from UTC of the original wall clock, in whole minutes. |

`utcTicks` lies from 0 to 3,155,378,975,999,999,999 (9999-12-31T23:59:59.9999999Z), `offsetMinutes` from −840 to 840 (−14:00 to +14:00), and the local time `utcTicks + offsetMinutes × 600,000,000` must also lie from 0 to 3,155,378,975,999,999,999, so an instant near either end of the range cannot carry an offset that moves its wall clock outside it. A value outside these ranges makes a row malformed and a parameter frame malformed. The instant is the value MQL compares and orders, and the offset keeps the wall clock the value was written in ([temporal text](../MqlReference/document-literals.md#temporal-text)). The engine's own instants, such as the `Meta` timestamps of a row ([engine-managed fields](rows.md#engine-managed-fields)), carry offset 0.

To convert from Unix time a client needs one constant: the Unix epoch 1970-01-01T00:00:00Z is tick 621,355,968,000,000,000, so `utcTicks = unixSeconds × 10,000,000 + 621,355,968,000,000,000` (or `unixMilliseconds × 10,000 + 621,355,968,000,000,000`), and the reverse subtracts the constant. A client that keeps only milliseconds or microseconds must keep the remaining ticks if it is to send the value back unchanged.

| Value | Bytes |
|-------|-------|
| `2024-06-15T10:00:00+02:00` | `00 80 B6 27 11 8D DC 08` `78 00` (`utcTicks` 638,540,352,000,000,000, offset 120) |

`DATEONLY` is a calendar date in 4 bytes: a signed 32-bit day number, the days since 0001-01-01, which is day 0. It lies from 0 to 3,652,058 (9999-12-31), and 1970-01-01 is day 719,162. `2024-06-15` is day 739,051, `EB 46 0B 00`.

`TIMEONLY` is a time of day in 8 bytes: a signed 64-bit count of ticks since midnight, from 0 to 863,999,999,999 (23:59:59.9999999). `10:30` is 378,000,000,000 ticks, `00 44 8E 02 58 00 00 00`.

A day number or a tick count outside its range makes a row malformed and a parameter frame malformed.

## STRING

A `STRING` is text in strict UTF-8 ([strict UTF-8](framing.md#strict-utf-8)): a byte sequence that is not well-formed UTF-8 makes a row malformed and a parameter frame malformed, and a client must not send text it cannot encode as strict UTF-8, such as a lone UTF-16 surrogate. The empty string is a value, distinct from NULL. A `STRING` carries a 4-byte length in every place except a schema, but what bounds it differs ([length prefixes](framing.md#length-prefixes)):

| Place | Bytes | The length |
|-------|-------|------------|
| A parameter, tag 1 | `[4 n][n bytes UTF-8]` | Signed 32-bit, 0 or more, the only bound of the text. |
| A field of a row | `[4 n][n bytes UTF-8]` | Signed 32-bit, and must equal the field's length from the [offset table](rows.md#offset-table) minus 4. |
| An element of an `ARRAY STRING` | `[4 n][n bytes UTF-8]` | Signed 32-bit, 0 or more. It frames the element ([arrays](rows.md#arrays)). |
| A pinned `STRING` key | `[4 n][n bytes UTF-8][8 revision]` | Signed 32-bit, 0 or more ([pinned references](rows.md#pinned-references)). |
| A name or text in a result schema | `[2 n][n bytes UTF-8]` | Signed 16-bit, 0 to 32,767 ([result schema](result-schema.md#fields)). |

## BYTES

A `BYTES` value is an opaque byte string of any length. The empty value is a present value, distinct from NULL ([field types](../MqlReference/ddl.md#field-types)). In a parameter (tag 8) it is `[4 n][n bytes]`, with a signed 32-bit length of 0 or more. In a field of a row it has no length of its own: its bytes are the whole field, whose length the [offset table](rows.md#offset-table) gives. As an element of an `ARRAY BYTES` it is `[4 n][n bytes]`.

## VECTOR

A `VECTOR(n)` is `n` IEEE 754 binary32 components, each 4 bytes little-endian, in order. The dimension `n` is 1 to 32,768 and every component is finite: a NaN or an infinity component makes a row malformed and a parameter frame malformed ([vector values](../MqlReference/vectors.md#vector-fields-and-values)).

In a field of a row the value is exactly `4 × n` bytes, with no header, and the dimension comes from the field's declaration in the [result schema](result-schema.md#type-specific-data). A field whose length is not `4 × n` is malformed. In a parameter (tag 14) the value carries its own dimension: `[4 n][4 × n bytes]`, with `n` a signed 32-bit integer from 1 to 32,768. The statement checks that dimension against the field or function the parameter meets.

| Place | Value | Bytes |
|-------|-------|-------|
| A parameter | `VECTOR[0.25, -1]` | `0E` `02 00 00 00` `00 00 80 3E` `00 00 80 BF` |
| A `VECTOR(2)` field | `VECTOR[0.25, -1]` | `00 00 80 3E` `00 00 80 BF` |

## Enums

An enum is no wire type of its own. A field of an enum type holds the member's underlying value in the enum's underlying type, `INT8`, `INT16`, `INT32`, `INT64` or `GUID`, written exactly as that type is: a row carries the number or GUID, never the member's label. The result schema names the field with that underlying type's byte and gives it the enum's identity: the field sets the enum flag and carries the enum's 16-byte GUID ([flag-gated sections](result-schema.md#flag-gated-sections)). For an `ARRAY` of an enum, the element field carries the identity. A client finds the enum's labels in the `[Mnemic].[Enums]` row whose `Id` is that GUID ([virtual collections](../MqlReference/system-collections.md#virtual-collections)), so it never matches enums by name.

A client binds an enum value as its underlying value, with that type's tag. A label is never read as a member ([enum values](../MqlReference/enums.md#using-enum-values-in-insert--update--where)).

## Parameter tags

Each parameter of a statement travels as its name followed by one tag byte and the value bytes that tag defines ([parameters](requests.md#parameters)). The tag also gives the parameter its MQL type wherever the statement types it ([supported parameter types](../MqlReference/parameters.md#supported-parameter-types)).

| Tag | Type | Value bytes after the tag |
|-----|------|---------------------------|
| 0 | NULL | none |
| 1 | `STRING` | `[4 n][n bytes]`: signed 32-bit `n`, 0 or more, then strict UTF-8 |
| 2 | `INT32` | `[4]` |
| 3 | `INT64` | `[8]` |
| 4 | `FLOAT64` | `[8]` IEEE 754 binary64 |
| 5 | `BOOL` | `[1]`: `00` or `01` |
| 6 | `GUID` | `[16]` RFC 9562 network byte order |
| 7 | `DATETIME` | `[8 utcTicks][2 offsetMinutes]` |
| 8 | `BYTES` | `[4 n][n bytes]`: signed 32-bit `n`, 0 or more |
| 9 | `DATEONLY` | `[4 day number]` |
| 10 | `TIMEONLY` | `[8 ticks since midnight]` |
| 11 | `DECIMAL` | `[4 lo][4 mid][4 hi][4 flags]` |
| 12 | `INT8` | `[1]` |
| 13 | `INT16` | `[2]` |
| 14 | `VECTOR` | `[4 n][4 × n bytes]`: signed 32-bit `n` from 1 to 32,768, then finite binary32 components |

Each value follows the rules of its type's section above. A tag above 14, a negative length, a value cut short, invalid UTF-8, a `BOOL` byte other than `00` or `01`, a `DECIMAL`, `DATETIME`, `DATEONLY` or `TIMEONLY` outside its range, and a `VECTOR` dimension outside 1 to 32,768 or with a non-finite component each make the whole request frame malformed ([malformed frames](framing.md#malformed-frames)). A value whose type the statement cannot use where the parameter appears is a statement error instead ([coercion edge cases](../MqlReference/parameters.md#coercion-edge-cases)).

| Parameter | Bytes |
|-----------|-------|
| `INT32` 7 | `02` `07 00 00 00` |
| `STRING` `'hi'` | `01` `02 00 00 00` `68 69` |
| NULL | `00` |

Some types have no tag:

- **`FLOAT32`**: send tag 4 with the `FLOAT64` that holds the same value exactly ([Floating point](#floating-point)).
- **`OBJECT` and `ARRAY`**: write the value as a [document literal](../MqlReference/document-literals.md) in the statement text. Each scalar inside it may be a parameter, such as `[Tags]: [@first, @second]`.
- **A pinned reference**: write `PIN(id, revision)` in the statement text, whose id and revision may each be a parameter ([pinned references](../MqlReference/ddl.md#pinned-references-pinned-references)).
- **An enum value**: send its underlying value with that type's tag ([Enums](#enums)).

The keys of change notifications are typed values written with these tags and encodings, and only the primary-key types occur there ([change notifications](push.md#change-notifications)).
