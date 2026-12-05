# Security

Connect over TLS and check the server's certificate by its fingerprint.

The server logs its certificate's SHA-256 fingerprint at every start. No authority vouches for it, so the client pins it.

Pass the fingerprint as the `pin` option of the client's settings.

| Error | Meaning |
| --- | --- |
| `ConnectionError` | The TLS handshake or the pin refused it. |
| `CodegenError` | A `tcps://` URL without a pin. |

## Pinning

Copy the fingerprint from the server's log.

```java
var tls = TlsOptions.builder()
        .pin("9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08")
        .build();
```

```python
tls = mnemic.TlsOptions(
    pin="9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08",
)
```

```ts
const shop = await connect(process.env.MNEMIC_URL!, {
  tls: { pin: '9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08' },
});
```

```csharp
// Pin this SHA-256 value client-side.
Console.WriteLine($"TLS certificate SHA-256: {server.CertificateSha256}");
```

## See also

- [Quickstart](quickstart.md)
