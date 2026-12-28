# Connecting

Connect to a database on a Mnemic server from a URL, and set what no URL carries, such as certificates and timeouts, in `ConnectionOptions`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

`Mnemic.connect` opens a connection from a URL, here the one `MNEMIC_URL` holds:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            System.out.println("connected at schema level " + shop.schemaLevel());
        }
    }
}
```

It prints:

```text
connected at schema level 1
```

`Mnemic.connect(url, options)` takes the `ConnectionOptions` beside the URL. `serverVersion()`, `database()` and `schemaLevel()` say what the connection is connected to, and closing it ends the connection ([closing](#closing)).

## The connection URL

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

- `tcps` connects over TLS 1.2 or 1.3. `tcp` connects without TLS, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The port is `5150` when the URL names none, the port a server listens on unless its operator chose another.
- The database is the one the connection opens. A connection as `sa` to a database the server does not have creates it. Any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- The host is a name, an IPv4 address or an IPv6 address in brackets, such as `[::1]`. The client tries every address a name resolves to, IPv6 and IPv4 taking turns. It starts the next one when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used.
- Several servers that hold the same data are named one after another, separated by commas, and `reads`, `staleness`, `direct` and `group` in the query say how the client chooses among them ([several servers](several-servers.md)).
- A `tcps` URL may end in `?fingerprint=` and the fingerprint of the server's certificate, which the client then trusts the server by ([a server's own certificate](#a-servers-own-certificate)). With several servers it may hold several, separated by commas.
- A URL of either scheme may hold `set.` parameters, such as `?set.slow_query_threshold=500ms`, which start the session with their values ([session parameters at connect](#session-parameters-at-connect)).
- Percent-encode a user name, password or database name that holds a character a URL reserves: a space, `@`, `:`, `/`, `?`, `#` or `%`. Or give the user and password to `ConnectionOptions.credentials`, which takes them as they are.

The client refuses a URL it cannot read with an `IllegalArgumentException` before anything is sent. Such a URL has a query parameter it does not know, a fragment or a second path segment, an empty user, host or port, or a `%` without two hexadecimal digits behind it ([URLs](../../Protocol/connection.md#urls)).

## One connection, one session

A `Connection` is one session on the server. A transaction, a migration and the settings `SET` makes belong to it. It is safe to share between threads: the statements of several threads are written to it at once and run one after another, in the order they were sent.

Its calls block the calling thread until the answer arrives. A virtual thread that waits holds no carrier thread, so run each unit of work on a virtual thread of its own:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

public class Main {
    public static void main(String[] args) throws Exception {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                ExecutorService threads = Executors.newVirtualThreadPerTaskExecutor()) {
            String customer = """
                    FROM [Shop].[Customers]
                    WHERE [Id] = @id
                    SELECT [Name]""";
            List<Future<Object>> names = List.of(
                    threads.submit(() -> shop.execute(customer, Map.of("id", 1))
                            .rows()
                            .getFirst()
                            .get("Name")),
                    threads.submit(() -> shop.execute(customer, Map.of("id", 2))
                            .rows()
                            .getFirst()
                            .get("Name")));
            for (Future<Object> name : names) {
                System.out.println(name.get());
            }
        }
    }
}
```

It prints:

```text
Ada Lindqvist
Bruno Costa
```

To run units of work side by side on the server, lease connections from a [pool](pooling.md) instead.

## A certificate an authority issued

The client accepts the server's certificate when an authority the Java platform trusts issued it for the host name in the URL, as a browser does. The platform's trust store is `cacerts`, or the one the system property `javax.net.ssl.trustStore` names.

The client sends the URL's host as the TLS server name. It sends none for a host that is an IP address, which the certificate's addresses must then name.

To trust another authority, give `TlsOptions` its certificates, or a `KeyStore` of them with `trustStore`, which the client trusts in place of the platform's. The quickstart's server signed its own certificate, so that certificate is its own authority. To try this against it, save the certificate as `authority.pem`. This program takes it from the server, and keeps it only when its key has the fingerprint `MNEMIC_URL` carries:

```java title="src/main/java/Main.java"
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.Base64;
import java.util.HexFormat;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

public class Main {
    public static void main(String[] args) throws Exception {
        URI url = URI.create(System.getenv("MNEMIC_URL"));
        String query = url.getRawQuery();
        if (query == null || !query.startsWith("fingerprint=")) {
            throw new IllegalStateException("MNEMIC_URL carries no ?fingerprint=");
        }
        byte[] fingerprint = HexFormat.of()
                .parseHex(query.substring("fingerprint=".length()).replace(":", ""));
        MessageDigest sha256 = MessageDigest.getInstance("SHA-256");
        X509Certificate[] presented = new X509Certificate[1];
        // The fingerprint vouches for the certificate, so the handshake checks it in place of an
        // authority, and keeps the certificate it checked.
        X509TrustManager byFingerprint = new X509TrustManager() {
            @Override
            public void checkServerTrusted(X509Certificate[] chain, String authType)
                    throws CertificateException {
                byte[] key = sha256.digest(chain[0].getPublicKey().getEncoded());
                if (!MessageDigest.isEqual(key, fingerprint)) {
                    throw new CertificateException("The key is not the one MNEMIC_URL names.");
                }
                presented[0] = chain[0];
            }

            @Override
            public void checkClientTrusted(X509Certificate[] chain, String authType)
                    throws CertificateException {
                throw new CertificateException("This program checks no client.");
            }

            @Override
            public X509Certificate[] getAcceptedIssuers() {
                return new X509Certificate[0];
            }
        };
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(null, new TrustManager[] {byFingerprint}, null);
        int port = url.getPort() < 0 ? 5150 : url.getPort();
        try (SSLSocket socket =
                (SSLSocket) context.getSocketFactory().createSocket(url.getHost(), port)) {
            socket.startHandshake();
        }
        Base64.Encoder base64 = Base64.getMimeEncoder(64, new byte[] {'\n'});
        String pem = "-----BEGIN CERTIFICATE-----\n"
                + base64.encodeToString(presented[0].getEncoded())
                + "\n-----END CERTIFICATE-----\n";
        Files.writeString(Path.of("authority.pem"), pem, StandardCharsets.US_ASCII);
        System.out.println("saved the server's certificate as authority.pem");
    }
}
```

It prints:

```text
saved the server's certificate as authority.pem
```

A fingerprint in the URL cannot stand beside authorities in the options ([details](#details)), and the URL of a server whose certificate an authority issued carries none. So this program cuts `?fingerprint=` off `MNEMIC_URL`, and trusts the server by `authority.pem`:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Mnemic;
import io.mnemic.client.TlsOptions;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.List;

public class Main {
    public static void main(String[] args) throws Exception {
        X509Certificate authority;
        try (InputStream pem = Files.newInputStream(Path.of("authority.pem"))) {
            CertificateFactory certificates = CertificateFactory.getInstance("X.509");
            authority = (X509Certificate) certificates.generateCertificate(pem);
        }
        ConnectionOptions options = ConnectionOptions.builder()
                .tls(TlsOptions.builder().trustCertificates(List.of(authority)).build())
                .build();
        String url = System.getenv("MNEMIC_URL");
        int query = url.indexOf('?');
        String byAuthority = query < 0 ? url : url.substring(0, query);
        try (Connection shop = Mnemic.connect(byAuthority, options)) {
            System.out.println("trusted by the authority, schema level " + shop.schemaLevel());
        }
    }
}
```

It prints:

```text
trusted by the authority, schema level 1
```

## A server's own certificate

A server given no certificate makes a self-signed one on its first start, keeps it with its data and logs its fingerprint at every start. Its log row's message begins `TLS enabled — certificate fingerprint`. No authority vouches for the certificate, so the client trusts it by that fingerprint, given in the URL, as the quickstart's `MNEMIC_URL` gives it:

```text
tcps://sa:<password>@localhost:5150/shop?fingerprint=<fingerprint>
```

The fingerprint is the SHA-256 of the certificate's public key, taken from the certificate's own `subjectPublicKeyInfo` bytes. It takes the place of the authority and the host name. The client accepts the certificate with that fingerprint and no other, and only inside its validity period.

A certificate that does not match fails the connection with a `ConnectionException` before the client sends its password. To keep the fingerprint apart from the URL, give it in code with `TlsOptions.builder().fingerprint(fingerprint)`.

### Details

- A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs, in the URL and in the option.
- The client refuses a fingerprint of another form, including one with a space, with an `IllegalArgumentException` before a socket opens.
- It refuses TLS options given with a `tcp://` URL the same way, by a connection and by a pool.
- A fingerprint in the URL and one in the options must name the same bytes, or the connection is refused the same way.
- A fingerprint in the URL beside a trust store or authorities in the options is refused too, since each would decide alone which certificate to trust.
- The server renews its certificate before it expires over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).

## Revocation

The client checks a certificate's revocation online by default, the same way on every operating system, since it uses the JDK's own PKIX validator rather than the system's. Once the handshake validated the chain, the validator checks every certificate of it below the trusted authority:

- by OCSP, where the certificate names a responder;
- by the revocation lists its distribution points name, only where OCSP gives no answer, so a certificate whose responder answers costs no list.

The client fetches such a list over HTTP when the validator asks for it: at most 16 MiB, with 5 seconds to connect and 5 to read, kept until its next update. Where it fetched no list that covers the certificate, the validator fetches from the distribution points itself, within the JDK's own bounds: by default 15 seconds to connect, 15 to read and 20 MiB. That happens when a point cannot be reached, its list is too large or unreadable, or it is no HTTP address.

The whole check runs inside the TLS handshake, so the handshake timeout bounds it, including every fetch ([timeouts](#timeouts-and-the-heartbeat)). A responder or distribution point that has not answered when the timeout passes is abandoned, and the connection fails with a `ConnectionException`.

A certificate reported revoked is refused. So is one whose status cannot be determined: it names no responder and no list, they cannot be reached, or their answer cannot be read. Such a server fails to connect until its certificate names a reachable responder or list, or until you turn the check off.

A certificate trusted by its fingerprint is checked only against the chain the server presents, since a fingerprint names no authority to ask. A lone self-signed certificate, as a server makes its own, has nothing to check. Such a certificate is refused only when it is reported revoked. `TlsOptions.builder().checkRevocation(false)` checks none.

## Mutual TLS

A server whose operator requires client certificates asks for one during the handshake. The client presents the key and certificate of a `KeyStore`, beside the fingerprint or the authority. The quickstart's server asks for none, so to try this, make a key and a certificate with `keytool`, which every JDK holds in its `bin` folder. The command writes `client.p12`:

```bash
keytool -genkeypair \
  -keyalg EC \
  -dname CN=shop-app \
  -keystore client.p12 \
  -storepass client-password
```

```powershell
keytool -genkeypair `
  -keyalg EC `
  -dname CN=shop-app `
  -keystore client.p12 `
  -storepass client-password
```

A second run of the command changes nothing: `keytool` refuses with `keytool error: java.lang.Exception: Key pair not generated, alias <mykey> already exists`, and `client.p12` keeps its key.

This program presents the key and its certificate:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Mnemic;
import io.mnemic.client.TlsOptions;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;

public class Main {
    public static void main(String[] args) throws Exception {
        char[] password = "client-password".toCharArray();
        KeyStore client = KeyStore.getInstance("PKCS12");
        try (InputStream in = Files.newInputStream(Path.of("client.p12"))) {
            client.load(in, password);
        }
        ConnectionOptions options = ConnectionOptions.builder()
                .tls(TlsOptions.builder().clientCertificate(client, password).build())
                .build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
            System.out.println("connected at schema level " + shop.schemaLevel());
        }
    }
}
```

It prints:

```text
connected at schema level 1
```

A server that asks for no certificate never sees it. To present the certificate a server's operator issued, keep it and its key in such a key store ([mutual TLS](../../security.md#mutual-tls)).

## Credentials outside the URL

A password in the URL ends up wherever the URL is kept. `ConnectionOptions.credentials` takes the user and password instead, and replaces any the URL holds, here from variables of their own. Set `SHOP_DB_USER` and `SHOP_DB_PASSWORD` to the quickstart's user and password:

```bash
export SHOP_DB_USER=sa
export SHOP_DB_PASSWORD=change-this-local-password
```

```powershell
$env:SHOP_DB_USER = "sa"
$env:SHOP_DB_PASSWORD = "change-this-local-password"
```

This program signs in with them:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Mnemic;

public class Main {
    public static void main(String[] args) {
        ConnectionOptions options = ConnectionOptions.builder()
                .credentials(System.getenv("SHOP_DB_USER"), System.getenv("SHOP_DB_PASSWORD"))
                .build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
            System.out.println("signed in, schema level " + shop.schemaLevel());
        }
    }
}
```

It prints:

```text
signed in, schema level 1
```

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). Give them to `ConnectionOptions`' `sessionParameter`, each a name and a value:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;

public class Main {
    public static void main(String[] args) {
        ConnectionOptions options = ConnectionOptions.builder()
                .sessionParameter("slow_query_threshold", "250ms")
                .build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
            Row row = shop.execute("SHOW slow_query_threshold").rows().getFirst();
            System.out.println(
                    "slow_query_threshold is " + row.get("Value") + ", from " + row.get("Source"));
        }
    }
}
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the connect gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `optionalSessionParameter(name, value)` gives an optional parameter. A database that does not have an optional parameter, or refuses its value, skips it. A required one fails the connect with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object) or [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value).
- A URL gives required ones as `set.` query parameters, such as `?set.slow_query_threshold=250ms`, percent-encoded as a database name is. A name the URL and the options both give must have the same value in both, required in both, or the connect throws `IllegalArgumentException` before a socket opens.
- Two names that differ only in case are the same parameter. A name given twice, an empty name, a name over 127 bytes, a value over 4,096 bytes and more than 64 parameters are refused before a socket opens. So is a name with a character other than an ASCII letter, a digit, `_` and `.`.
- A server that predates session parameters at connect fails a connect that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- A pool's connections give the parameters of the `ConnectionOptions` that `PoolOptions.connection` gives ([the pool](pooling.md#session-parameters)).
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A URL without a database opens none, and its connection's `database()` is empty. So does a database of [white space](../../Protocol/framing.md#white-space) alone, including a no-break space or an ideographic space. A database that is not blank is sent as the URL decodes it, with any white space around the name.

Such a connection runs the statements that act on the server itself, such as listing its databases. This program connects to the server of `MNEMIC_URL` without its database:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.net.URI;

public class Main {
    public static void main(String[] args) {
        URI shop = URI.create(System.getenv("MNEMIC_URL"));
        String query = shop.getRawQuery() == null ? "" : "?" + shop.getRawQuery();
        String server = shop.getScheme() + "://" + shop.getRawAuthority() + "/" + query;
        try (Connection connection = Mnemic.connect(server)) {
            int databases = connection.execute("LIST DATABASE").rows().size();
            System.out.println("database: '" + connection.database() + "'");
            System.out.println(databases + " databases");
        }
    }
}
```

It prints:

```text
database: ''
<n> databases
```

## Timeouts and the heartbeat

A connection that passes one of its bounds is closed and fails with a `ConnectionException`. `ConnectionOptions` changes each bound:

| Bound | Default | Option | What it bounds |
|---|---|---|---|
| Connect timeout | 5 s | `connectTimeout` | Opening the TCP connection: resolving the host's name and trying every address it resolves to, in total. |
| Handshake timeout | 10 s | `handshakeTimeout` | The TLS handshake in total, however slowly the server sends its part, including the certificate's [revocation](#revocation) check and every fetch it makes. |
| Connect answer timeout | 30 s | `connectAnswerTimeout` | The server's answer to the connect request, the server's own deadline for it. |

A connection that sends nothing for its heartbeat interval, 20 seconds by default, sends a ping, which keeps it inside the server's idle limit. `heartbeatInterval(Duration.ZERO)` turns that off, and `ping()` sends one on demand and returns the round trip.

Three more options bound what a connection holds:

- `cancellationGrace` bounds how long a cancelled statement's answer may take ([cancellation](cancellation.md)).
- `rowBuffer` bounds how many rows of each result the connection holds that you have not read ([streaming rows](queries.md#streaming-rows)).
- `notificationBuffer` bounds how many notifications of each subscription it holds ([reading notifications](subscriptions.md#reading-notifications)).

## Closing

`close()` closes a connection, best at the end of a `try`-with-resources block. Closing fails the statements still awaiting their answers, and the server rolls back what the session left open, so read every answer you need first.

`isOpen()` says whether a connection is still open, or was closed by `close` or a failure. `reset()` keeps the connection and returns its session to the state a new connection has: it rolls back a transaction or a migration, ends subscriptions and clears what `SET` changed.

## See also

- [Sessions](../../MqlReference/connecting.md)
- [Connection URLs](../conventions.md#connection-urls)
- [TLS](../conventions.md#tls)
- [The pool](pooling.md)
- [Security](../../security.md)
