# Security

Connect over TLS and check the server's certificate by its fingerprint.

<a id="tls--certificate-pinning-self-signed-servers"></a>

## Certificate fingerprints

The server logs its certificate's SHA-256 fingerprint at every start, and a client given that fingerprint accepts that certificate and no other.

`shop.ping()` measures a round trip over the TLS connection, and a pinned reference read over it arrives as a `PinnedReference`, which `PinnedRef<Guid>` declares in .NET.

A link to [the old anchor](#tls--certificate-pinning-self-signed-servers) still lands here.

## Pinned references

A pinned reference records the revision it pins, and `SetNull` clears the complete pin. `ValueSpec(MqlType.GUID, pinned=True)` declares one in Python.

| Column | Meaning |
| --- | --- |
| `IsPinned` | Whether the reference is pinned to a revision. |
| `BufferPoolUnderPinWriteBacks` | Pages written back while the buffer pool held them pinned. |

```sql
-- A pin of a price list's revision, which no reference checks
INSERT INTO [Shop].[Orders] ([Id], [Tariff]) VALUES (1, PIN(@tariff, 3))
```

## See also

- [Clean fixture](README.md)
