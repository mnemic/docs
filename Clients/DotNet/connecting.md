# Connecting

Open a database on a Mnemic server with `OpenRemoteAsync`, and dispose it when your work is done.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var count = await shop.QueryAsync<ProductCount>("""
    FROM [Shop].[Products]
    SELECT COUNT(*) AS [Products]
    """);

Console.WriteLine($"Connected to shop, which holds {count[0].Products} products");

public sealed class ProductCount {
    public long Products { get; set; }
}
```

It prints:

```text
Connected to shop, which holds 5 products
```

`OpenRemoteAsync` returns a `MnemicDatabase`, one session on the server. Disposing it gives its connection back to the [pool](pooling.md).

## The connection string

```
tcps://user:password@host:port/database[?fingerprint=<fingerprint>]
```

- `tcps` connects over TLS. `tcp` connects without it, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The host is a name, an IPv4 address or an IPv6 address in brackets, such as `[::1]` or `[::ffff:192.0.2.1]`, without a zone. The client tries every address a name resolves to, IPv6 and IPv4 taking turns, and starts the next one when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used.
- The port may be left out, which names `5150`, the port a server listens on unless its operator chose another.
- The database is the one the connection opens. A connection as `sa` to a database the server does not have creates it. Any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- A user name, password or database name with a character a URL reserves, such as a space, `@`, `:`, `/`, `?`, `#` or `%`, is percent-encoded, as `Uri.EscapeDataString` does.
- `?fingerprint=` trusts a server's own certificate by its fingerprint ([a server's own certificate](#a-servers-own-certificate)).
- `?set.slow_query_threshold=500ms` starts the session with that value ([session parameters at connect](#session-parameters-at-connect)).

The client reads the string by the [grammar](../../Protocol/connection.md#urls) every client shares. Before it connects, it refuses with `ArgumentException` a string with a query other than its fingerprint and `set.` parameters, a fragment, a second path segment, or user information without a user name.

## A certificate an authority issued

A URL without `?fingerprint=` trusts the server's certificate when an authority the operating system trusts issued it for the host name in the URL, as a browser does, and it has not been [revoked](#revocation).

The host in the URL is the name the client sends as the TLS server name and checks the certificate for, whatever other TLS options you set. A URL whose host is an IP address sends no server name and is checked against the addresses the certificate names. When the certificate names the server by another name than the one you connect to, as through a tunnel, give that name as `ClientTlsOptions.TargetHost`.

The client uses only TLS 1.2 and TLS 1.3. `ClientTlsOptions.Protocols` narrows them to one, and anything else is refused before a socket opens. A `tcps` URL speaks TLS from its first byte, with no upgrade from plain TCP, and TLS options given with a `tcp` URL are refused with `InvalidOperationException` before a socket opens. A certificate the client refuses fails the open with `AuthenticationException`, whose message says why, such as the fingerprint the server presented beside the one the client was given.

## A server's own certificate

A server given no certificate makes a self-signed one on its first start, keeps it with its data, and logs its fingerprint at every start, in a log row whose message begins `TLS enabled — certificate fingerprint`. No authority vouches for that certificate, so the client trusts it by the fingerprint the URL carries, as the quickstart's `MNEMIC_URL` does.

The fingerprint is the SHA-256 of the certificate's public key, taken from its `subjectPublicKeyInfo` bytes. It takes the place of the authority and the host name: the client accepts the certificate with that fingerprint and no other, while the certificate is within its validity period and no revocation check reports it revoked. The host in the URL is still the server name the client sends.

`ClientTlsOptions.ServerCertificateFingerprint` gives the fingerprint in code instead, for an application that keeps it apart from the URL. Here the program takes it out of `MNEMIC_URL` to show the option:

```csharp
using Mnemic.Client.Remote;

var url = new UriBuilder(Environment.GetEnvironmentVariable("MNEMIC_URL")!);
var fingerprint = MnemicConnectionUrl.Parse(url.Uri.AbsoluteUri).Fingerprint!;
url.Query = "";

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    url.Uri.AbsoluteUri,
    options => { },
    transport => transport.Tls = new ClientTlsOptions {
        ServerCertificateFingerprint = fingerprint,
    });

Console.WriteLine($"Trusted the certificate by its fingerprint, {fingerprint.Length} digits");
```

It prints:

```text
Trusted the certificate by its fingerprint, 64 digits
```

### Details

- A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs, in the URL and in the option.
- One of another form is refused before a socket opens: with `ArgumentException` in the URL, and with `InvalidOperationException` in the option.
- A fingerprint in the URL applies to whatever `ClientTlsOptions` the transport callback gives. A fingerprint in both must name the same bytes, or the open fails with `InvalidOperationException` before a socket opens.
- The server renews its certificate over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).
- A `ServerCertificateValidator` callback decides on its own, in place of the operating system's trust. A pool shares connections only between opens that pass the same callback instance. A callback beside a fingerprint, in the URL or the option, fails the open with `InvalidOperationException` before a socket opens.
- `AcceptAnyServerCertificate = true` accepts every certificate, for a development machine that does not know the fingerprint yet. It leaves the connection as open to an attacker in the middle as one without TLS, so it never reaches production. Beside a fingerprint it has no effect.

## Revocation

The client checks a certificate's revocation through the operating system's own chain validation, on Windows, Linux and macOS, online by default:

- A certificate an authority issued is checked along its chain to the authority. It is refused when a check reports it revoked, and when the operating system reports that its revocation could not be determined, as when the authority cannot be reached.
- A certificate trusted by its fingerprint is checked only against the chain the server presents, since a fingerprint names no authority to ask. It is refused only when a check reports it revoked, so a self-signed certificate, whose revocation cannot be determined, is accepted.

`ClientTlsOptions.ServerCertificateRevocationMode` sets the check to `Offline`, which checks only against revocation information the system already holds, or to `NoCheck`, for an authority that publishes none. Opens with different revocation settings never share a pooled connection.

## Mutual TLS

A server that asks clients for a certificate of their own is given one as `ClientCertificate`. The certificate carries its private key, and one without is refused before a socket opens.

The quickstart's server asks for none, so to try this, make a certificate first. This program writes a self-signed one and its key to `client.pfx`, in the folder you run it in:

```csharp
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
var request = new CertificateRequest("CN=shop-app", key, HashAlgorithmName.SHA256);
using var made = request.CreateSelfSigned(DateTimeOffset.UtcNow, DateTimeOffset.UtcNow.AddDays(30));
File.WriteAllBytes("client.pfx", made.Export(X509ContentType.Pfx));

Console.WriteLine("Wrote client.pfx");
```

It prints:

```text
Wrote client.pfx
```

A server that asks for a certificate accepts only one that an authority it trusts issued ([mutual TLS](../../security.md#mutual-tls)), so an application presents the one its operator gives it. This program presents the certificate in `client.pfx`:

```csharp
using System.Security.Cryptography.X509Certificates;
using Mnemic.Client.Remote;

using var certificate = X509CertificateLoader.LoadPkcs12FromFile("client.pfx", password: null);

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { },
    transport => transport.Tls = new ClientTlsOptions { ClientCertificate = certificate });

Console.WriteLine($"Connected with a certificate that holds its key: {certificate.HasPrivateKey}");
```

It prints:

```text
Connected with a certificate that holds its key: True
```

The fingerprint in `MNEMIC_URL` still trusts the server's certificate, beside the client certificate. The server decides whether it accepts the client certificate, and refuses the handshake when it does not ([security](../../security.md#certificate-fingerprints)). Under TLS 1.3 that refusal reaches the client after its side of the handshake, so the open throws an `IOException` saying the connection ended after the TLS handshake, before the server answered the Connect ([troubleshooting](../../troubleshooting.md#the-connection-ends-after-the-tls-handshake)). Under TLS 1.2, which .NET speaks on macOS, it reaches the client within the handshake, so the open throws an `AuthenticationException` saying the connection ended in the TLS handshake. Opens with different client certificates never share a pooled connection.

## Credentials outside the connection string

A password in the URL ends up wherever the URL is kept. The transport callback takes the credentials instead, and they take the place of any in the URL. Here the program moves them out of `MNEMIC_URL` to show the option:

```csharp
using System.Net;
using Mnemic.Client.Remote;

var url = new UriBuilder(Environment.GetEnvironmentVariable("MNEMIC_URL")!);
var credentials = new NetworkCredential(
    Uri.UnescapeDataString(url.UserName),
    Uri.UnescapeDataString(url.Password));
(url.UserName, url.Password) = ("", "");

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    url.Uri.AbsoluteUri,
    options => { },
    transport => transport.Credentials = credentials);

Console.WriteLine($"Signed in as {credentials.UserName}, with no password in the URL");
```

It prints:

```text
Signed in as sa, with no password in the URL
```

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). Give them as `transport.SessionParameters` in the transport callback:

```csharp
using Mnemic.Abstractions.Storage;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { },
    transport => transport.SessionParameters = ConnectSessionParameters.Empty
        .With("slow_query_threshold", "250ms"));

var threshold = await shop.QueryAsync<SessionParameter>("SHOW slow_query_threshold");

Console.WriteLine($"slow_query_threshold is {threshold[0].Value}, from {threshold[0].Source}");

public sealed class SessionParameter {
    public string Name { get; set; } = "";
    public string Value { get; set; } = "";
    public string Source { get; set; } = "";
    public string Description { get; set; } = "";
}
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

A connection string gives them too, as `set.` query parameters, such as `tcps://app@db.example.com/shop?set.slow_query_threshold=250ms`. Each is required, and its name and value are percent-encoded as a database name is.

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the open gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `With(name, value)` adds a required parameter, and `With(name, value, optional: true)` an optional one. Two names that differ only in case are the same parameter, and the later `With` replaces the earlier. A name holds only ASCII letters, digits, `_` and `.`, and `With` refuses another with `ArgumentException`.
- A required parameter the database does not have fails the open with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object), and a value it refuses with [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value). An optional one is skipped instead.
- A server that predates session parameters at connect fails an open that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- A name the connection string and `SessionParameters` both give must have the same value in both, required in both, or the open fails with `InvalidOperationException` before a socket opens. So do parameters that, with the database name and the credentials, do not fit the 16 383 bytes of a `Connect`.
- The parameters are part of what the [pool](pooling.md#session-parameters) keeps connections apart by.
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A URL without a database, or whose database is [white space](../../Protocol/framing.md#white-space) alone, opens no database. It runs the statements that act on the server itself, such as listing its databases:

```csharp
using Mnemic.Client.Remote;

var url = new UriBuilder(Environment.GetEnvironmentVariable("MNEMIC_URL")!) { Path = "/" };

await using var server = await MnemicDatabaseExtensions.OpenRemoteAsync(
    url.Uri.AbsoluteUri,
    options => { });

foreach (var name in await server.ListDatabasesAsync())
    Console.WriteLine(name);
```

It prints:

```text
...
shop
...
```

The server's version is known from the moment the connection opens:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var remote = (RemoteClient)await shop.GetClientAsync();
var server = remote.Diagnostics!;
var major = server.ServerSemanticVersion.Split('.')[0];

Console.WriteLine($"Mnemic {major}, protocol {server.ProtocolVersion}");
```

It prints:

```text
Mnemic 1, protocol 1
```

`ServerSemanticVersion` is the server's release, such as `1.0.0`, followed by `+` and its build where the build names one. Every 1.x server serves the clients of every earlier 1.x release ([compatibility](../../compatibility.md#compatibility-within-1x)).

## Timeouts and the heartbeat

Opening a connection fails with `TimeoutException`, and the connection closes, when one of its bounds passes:

| Bound | What it covers |
|---|---|
| The pool's `ConnectTimeout`, 5 seconds by default | Opening the TCP connection: resolving the host's name and trying every address it resolves to. |
| `ClientTlsOptions.HandshakeTimeout`, 10 seconds by default | The whole TLS handshake, including the operating system's check of the server's certificate with its online revocation check, and a validator of yours. |
| The pool's `ConnectAnswerTimeout`, 30 seconds by default | The server's answer to the client's `Connect`, the server's own deadline for authenticating a connection. |

A pooled open of a new connection is bounded by the three together, and never by the pool's `AcquireTimeout`. A pool of your own sets the first and the last ([sizing and waiting](pooling.md#sizing-and-waiting)). The open's cancellation token fails it with `OperationCanceledException` instead. Where .NET looks a name up with a call that cannot be stopped, as on Linux and macOS, the client stops waiting for the lookup, which finishes on a thread-pool thread with its answer dropped.

An open connection that sent nothing for 20 seconds sends a `Ping`. That keeps it inside the server's limit for a silent connection, 60 seconds unless its operator chose another. `transport.HeartbeatInterval` in the transport callback changes the interval, and `TimeSpan.Zero` turns the pings off. A statement runs as long as the server lets it ([statement timeouts](cancellation.md#statement-timeouts)), and its own cancellation token stops it sooner ([cancellation](cancellation.md)).

## How long to keep a database open

An open `MnemicDatabase` is one session on one connection at a time. The statements sent on it run one after another, in the order they were sent, also when several callers send them at once. So work that should run in parallel opens a database for each. A transaction, a migration, and settings made with `SET` belong to the session.

Open a database for a unit of work, such as a request or a job, and dispose it when the work is done. Disposing it resets the session, which rolls back a transaction left open and ends its subscriptions, and returns the connection to a [pool](pooling.md) the process shares.

Opening a database checks each class it registers against its collection, so every open registers the classes it uses. Keeping the registrations in one method lets every unit of work open the database the same way:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Configuration;

Console.WriteLine(await PriceOfAsync("ELE-2001") is { } price
    ? $"ELE-2001 costs {price}"
    : "ELE-2001 is not in the catalog");

static async Task<decimal?> PriceOfAsync(string sku) {
    await using var shop = await Shop.OpenAsync();
    var product = await shop.GetCollection<string, Product>("[Shop].[Products]").GetAsync(sku);

    return product?.Body.Price;
}

static class Shop {
    public static Task<MnemicDatabase> OpenAsync(CancellationToken cancellationToken = default) {
        return MnemicDatabaseExtensions.OpenRemoteAsync(
            Environment.GetEnvironmentVariable("MNEMIC_URL")!,
            Configure,
            cancellationToken);
    }

    static void Configure(DatabaseOptions options) {
        options.Collection<Product>(
            "[Shop].[Products]",
            collection => collection.HasKey(product => product.Sku));
    }
}

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
ELE-2001 costs 2490
```

A database moves to a new session only after the `ROLLBACK` of a transaction function failed ([transactions](transactions.md#when-transactions-collide)).

## Read a connection string without connecting

To take a URL from your user, as Studio's Connect dialog does, read it with `MnemicConnectionUrl.TryParse`. It reads the URL by the grammar `OpenRemoteAsync` reads it by, and connects to nothing. Here the user pasted two URLs, the second with the wrong scheme:

```csharp
using Mnemic.Client.Remote;

string[] pasted = [
    "tcps://app@db.example.com:5150/shop?fingerprint="
        + "9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08",
    "https://app:app-password@db.example.com:5150/shop",
];

foreach (var text in pasted) {
    if (MnemicConnectionUrl.TryParse(text, out var url, out var refusal))
        Console.WriteLine($"{url.User} on {url.Host}:{url.Port}, database {url.Database}");
    else
        Console.WriteLine(refusal);
}
```

It prints:

```text
app on db.example.com:5150, database shop
The connection URL is refused: it must begin with tcp:// or tcps://.
```

For a URL the client refuses, `TryParse` returns `false` with the reason `OpenRemoteAsync` would give. The reason names the rule the URL breaks and never repeats the URL, so it never shows the password the second URL holds. `MnemicConnectionUrl.Parse` throws an `ArgumentException` with that reason instead, whose `ParamName` is `url`.

The parts are `Scheme`, `Host`, `Port`, `Database`, `User`, `Password`, `Fingerprint` and `SessionParameters`, the `set.` parameters, none when the URL has no `set.` parameter. `Port` is `5150` when the URL names none. `User`, `Password` and `Fingerprint` are `null` when the URL holds none, and `Fingerprint` is in upper case. The parsed value's own text, its `ToString()`, leaves the password out.

## See also

- [Sessions](../../MqlReference/connecting.md) in the MQL reference: the URL, TLS and request options every client shares.
- [Connection URLs](../conventions.md#connection-urls) and [certificate fingerprints](../conventions.md#certificate-fingerprints) in the client conventions.
- [The pool](pooling.md): the connections every open shares.
