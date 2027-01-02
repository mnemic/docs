# Connecting

Connect to a Mnemic server with a URL, and trust its certificate by an authority or by its fingerprint.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

`Connection::connect` opens a connection from a URL, here the one `MNEMIC_URL` holds, and `close` ends it:

```rust title="src/main.rs"
use std::env;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;
    println!("connected at schema level {}", shop.schema_level());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
connected at schema level 1
```

A connection is one session on the server ([one connection, one session](#one-connection-one-session)). `schema_level` is the level its database's migrations reached ([schema levels](codegen.md#schema-levels)).

## The connection URL

`Config::parse` reads a URL into a `mnemic::Config`, which holds what the URL names and the options no URL carries. `Connection::connect_with` connects with it:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    println!(
        "user {}, TLS {}, fingerprint {}",
        config.user().unwrap_or_default(),
        config.is_tls(),
        config.certificate_fingerprint().is_some()
    );

    let shop = Connection::connect_with(&config).await?;
    println!(
        "connected to the URL's database: {}",
        shop.database() == config.database()
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
user sa, TLS true, fingerprint true
connected to the URL's database: true
```

`Connection::connect(url)` parses a URL and connects in one call, and `"…".parse::<Config>()` reads a URL as `Config::parse` does. A URL has this form:

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

- `tcps` connects over TLS 1.2 or 1.3. `tcp` connects without TLS, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The port is `5150` when the URL names none.
- The database is the one the connection opens. A connection as `sa` to a database the server does not have creates it, and any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- The host is a name, an IPv4 address or an IPv6 address in brackets, such as `[::1]`. The client tries every address a name resolves to, IPv6 and IPv4 taking turns, and starts the next one when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used.
- `fingerprint`, a query parameter that names one server's certificate, trusts that certificate by its fingerprint, on a `tcps` URL alone ([a server's own certificate](#a-servers-own-certificate)).
- A URL may name several servers that hold the same data, separated by commas, and say with `reads`, `staleness`, `direct` and `group` how to use them ([several servers](several-servers.md#give-the-addresses)).
- `set.` parameters, such as `?set.slow_query_threshold=500ms`, start the session with their values, on either scheme ([session parameters at connect](#session-parameters-at-connect)).
- A user name, password or database name that holds a character a URL reserves, such as a space, `@`, `:`, `/`, `?`, `#` or `%`, is percent-encoded. `Config::with_credentials` and `Config::with_database` take such a name as it is.

The client refuses a URL that breaks the grammar before it sends anything, with an `Error::Refused` whose `rule()` names the rule the URL broke ([URLs](../../Protocol/connection.md#urls)). Such a URL has one of these:

- a query parameter other than `fingerprint`, `reads`, `staleness`, `direct`, `group` and `set.` with a parameter's name
- a fingerprint named twice, of another form or on a `tcp` URL
- a `set.` parameter without `=`, with an empty name, a name over 127 bytes or a value over 4,096 bytes, named twice without regard to case, or more than 64 of them
- a `set.` name with a character other than an ASCII letter, a digit, `_` and `.`
- a fragment, a second path segment or a second `@`
- an empty user name, host or port
- a `%` without two hexadecimal digits

## One connection, one session

A `Connection` is one session on the server. It is a handle that clones cheaply and is `Send` and `Sync`, so the statements of several tasks are written to it at once. They run one after another, in the order they were sent:

```rust title="src/main.rs"
use std::env;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (customers, payments) = tokio::try_join!(
        shop.execute(
            "FROM [Shop].[Customers]
             SELECT COUNT(*) AS [Count]"
        ),
        shop.execute(
            "FROM [Shop].[Payments]
             SELECT COUNT(*) AS [Count]"
        ),
    )?;
    let customers: i64 = customers.rows()[0].get("Count")?;
    let payments: i64 = payments.rows()[0].get("Count")?;
    println!("{customers} customers, {payments} payments");

    let worker = shop.clone();
    let reviews = tokio::spawn(async move {
        let counted = worker
            .execute(
                "FROM [Shop].[Reviews]
                 SELECT COUNT(*) AS [Count]",
            )
            .await?;
        counted.rows()[0].get::<i64>("Count")
    });
    println!("{} reviews", reviews.await??);
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
3 customers, 3 payments
3 reviews
```

A transaction, a migration and the settings `SET` makes belong to the session. To run units of work side by side on the server, open a connection for each, or lease them from [the pool](pooling.md).

## A certificate an authority issued

The client accepts the server's certificate when an authority the operating system trusts issued it for the host name in the URL, as a browser does. It checks the certificate through the platform's own verifier, and such a server's URL names no fingerprint.

To trust other authorities, give them to `Config::with_root_certificates`, which trusts them in place of the system's. The quickstart's server signed its own certificate, so that certificate is its own authority. To try this against it, save the certificate as `authority.pem` in your project folder. This program takes it from the server with rustls, the TLS library the client is built on, and keeps it only when its key has the fingerprint `MNEMIC_URL` carries. It needs rustls and pem, which writes the certificate as PEM:

```shell
cargo add rustls
cargo add pem
```

```rust title="src/main.rs"
use std::env;
use std::net::TcpStream;
use std::sync::{Arc, Mutex};

use mnemic::tls::CertificateDer;
use mnemic::{CertificateFingerprint, Config};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{aws_lc_rs, verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{ServerName, UnixTime};
use rustls::{ClientConfig, ClientConnection, DigitallySignedStruct, Error, SignatureScheme};

/// Accepts the certificate whose key has the fingerprint, and keeps it.
#[derive(Debug)]
struct ByFingerprint {
    fingerprint: CertificateFingerprint,
    kept: Mutex<Option<CertificateDer<'static>>>,
}

impl ServerCertVerifier for ByFingerprint {
    fn verify_server_cert(
        &self,
        certificate: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        if CertificateFingerprint::of_certificate(certificate).ok() != Some(self.fingerprint) {
            return Err(Error::General(
                "the certificate has another fingerprint".into(),
            ));
        }
        *self.kept.lock().unwrap() = Some(certificate.clone().into_owned());
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        let algorithms = aws_lc_rs::default_provider().signature_verification_algorithms;
        verify_tls12_signature(message, certificate, signature, &algorithms)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        let algorithms = aws_lc_rs::default_provider().signature_verification_algorithms;
        verify_tls13_signature(message, certificate, signature, &algorithms)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        aws_lc_rs::default_provider()
            .signature_verification_algorithms
            .supported_schemes()
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let fingerprint = *config
        .certificate_fingerprint()
        .ok_or("MNEMIC_URL names no fingerprint")?;
    let verifier = Arc::new(ByFingerprint {
        fingerprint,
        kept: Mutex::new(None),
    });
    let tls = ClientConfig::builder_with_provider(Arc::new(aws_lc_rs::default_provider()))
        .with_safe_default_protocol_versions()?
        .dangerous()
        .with_custom_certificate_verifier(verifier.clone())
        .with_no_client_auth();
    let name = ServerName::try_from(config.host().to_owned())?;
    let mut connection = ClientConnection::new(Arc::new(tls), name)?;
    let mut socket = TcpStream::connect((config.host(), config.port()))?;
    while connection.is_handshaking() {
        connection.complete_io(&mut socket)?;
    }

    let certificate = verifier
        .kept
        .lock()
        .unwrap()
        .take()
        .ok_or("no certificate came")?;
    let pem = pem::encode(&pem::Pem::new("CERTIFICATE", certificate.to_vec()));
    std::fs::write("authority.pem", pem)?;
    println!("saved the certificate with the fingerprint as authority.pem");
    Ok(())
}
```

It prints:

```text
saved the certificate with the fingerprint as authority.pem
```

`mnemic::tls::PemObject` reads the authorities from PEM. They take the place of the fingerprint, which cannot stand beside them ([a server's own certificate](#a-servers-own-certificate)). So this program connects by `MNEMIC_URL` without its `?fingerprint=`, as the URL of a server whose certificate an authority issued has none:

```rust title="src/main.rs"
use std::env;

use mnemic::tls::{CertificateDer, PemObject};
use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let authorities =
        CertificateDer::pem_file_iter("authority.pem")?.collect::<Result<Vec<_>, _>>()?;
    let url = env::var("MNEMIC_URL")?;
    let without_fingerprint = url.split('?').next().unwrap_or_default();
    let config = Config::parse(without_fingerprint)?.with_root_certificates(authorities);

    let shop = Connection::connect_with(&config).await?;
    println!("trusted by authority.pem: {}", shop.is_open());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
trusted by authority.pem: true
```

### Details

- `Config::with_extra_root_certificates` trusts the authorities it is given besides the system's. The platform's verifier checks a certificate they issued as it checks one the system trusts, including its revocation.
- On Android, whose verifier takes no authorities besides its own, a connection given extra ones is refused before a socket opens. `with_root_certificates` trusts an authority there.
- An authority that is no certificate a verifier can read, such as a `CERTIFICATE` block holding other bytes, is refused before a socket opens, named by its position. `mnemic::tls::check_root_certificates` refuses it the same way, for a program that checks what it read before it connects.
- The client sends the URL's host as the TLS server name. It sends none for a host that is an IP address, which the certificate then names instead.

## A server's own certificate

A server given no certificate makes a self-signed one on its first start and keeps it with its data. It logs the certificate's fingerprint at every start, in a log row whose message begins `TLS enabled — certificate fingerprint`. No authority vouches for the certificate, so the client trusts it by that fingerprint, which the URL's `fingerprint` parameter gives, as the quickstart's `MNEMIC_URL` does:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let fingerprint = config
        .certificate_fingerprint()
        .ok_or("MNEMIC_URL names no fingerprint")?;
    println!("a fingerprint of {} bytes", fingerprint.as_bytes().len());

    let shop = Connection::connect_with(&config).await?;
    println!("trusted by its fingerprint: {}", shop.is_open());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
a fingerprint of 32 bytes
trusted by its fingerprint: true
```

The fingerprint is the SHA-256 of the certificate's public key, taken from the certificate's own `subjectPublicKeyInfo` bytes. `CertificateFingerprint::of_certificate` takes it from a certificate a program holds. It takes the place of the authority and the host name: the client accepts the certificate with that fingerprint and no other, while the current time lies within the certificate's validity period. The host in the URL is still the server name the client sends.

To keep the fingerprint apart from the URL, give it to `Config::with_certificate_fingerprint`, here from `MNEMIC_TLS_FINGERPRINT`. Set it to the fingerprint the server logged, the one `MNEMIC_URL` carries:

```bash no-run
export MNEMIC_TLS_FINGERPRINT=<fingerprint>
```

```powershell no-run
$env:MNEMIC_TLS_FINGERPRINT = "<fingerprint>"
```

```rust title="src/main.rs"
use std::env;

use mnemic::{CertificateFingerprint, Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let fingerprint: CertificateFingerprint = env::var("MNEMIC_TLS_FINGERPRINT")?.parse()?;
    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_certificate_fingerprint(fingerprint);

    let shop = Connection::connect_with(&config).await?;
    println!("trusted by MNEMIC_TLS_FINGERPRINT: {}", shop.is_open());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
trusted by MNEMIC_TLS_FINGERPRINT: true
```

### Details

- A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs, in the URL and in `CertificateFingerprint`'s `parse`.
- Give the fingerprint in the URL or in `with_certificate_fingerprint`, or the same bytes in both, and never beside `with_root_certificates` or `with_extra_root_certificates`. Every client shares this rule ([certificate fingerprints](../conventions.md#certificate-fingerprints)).
- The server renews its certificate before it expires over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).

Before a socket opens, the client refuses anything else with an `Error::Refused`:

| Given | What the refusal says |
|---|---|
| A fingerprint of another form, in the URL or given to `CertificateFingerprint`'s `parse` | `a certificate fingerprint is 64 hexadecimal digits, in either case, with an optional : between two pairs`. In the URL, its `rule()` is `fingerprint`. |
| Fingerprints in the URL and in `with_certificate_fingerprint` that name different keys | `the URL's certificate fingerprint <url> and the one with_certificate_fingerprint gave, <option>, name different keys: give one of them, or the same in both` |
| A fingerprint beside `with_root_certificates` or `with_extra_root_certificates` | `a certificate fingerprint and root certificates would each decide alone which certificate to trust: give one of them` |

A certificate with another fingerprint fails the connection with an `Error::Connection`, before the client sends its password. Its message names both fingerprints: `the TLS handshake with <host>:<port> refused the server's certificate: its fingerprint is <presented>, not the trusted <trusted>`. A certificate with that fingerprint but outside its validity period fails it with a message that ends `refused the server's certificate: it has expired`, or `it is not valid yet`.

## Revocation

The client checks a certificate's revocation with what the platform's verifier, `rustls-platform-verifier`, checks, and refuses a certificate the platform reports revoked:

| Platform | What is checked | What a status the platform cannot determine does |
|---|---|---|
| Windows | The server's own certificate, through the operating system's certificate chain engine, online, by OCSP or a CRL and a stapled OCSP response, within 10 seconds for the retrievals together. The authorities above it are not checked. Revoked refuses it. | Accepts the certificate: the chain policy ignores an offline or unknown revocation status. |
| macOS, iOS | The chain, as the Security framework's default trust evaluation of a TLS server checks it, with the revocation information the system keeps and a stapled OCSP response. Revoked refuses it. | Accepts the certificate: the system's default checking does not require a positive answer. |
| Android | On Android 7.0 (API level 24) and later, the server's own certificate, through the Android trust manager, by a stapled OCSP response or else online, by OCSP or a CRL. The authorities above it are not checked, and earlier versions check nothing. Revoked refuses it. | Accepts the certificate: the check is soft-fail, so a responder that cannot be reached is no answer. |
| Linux and every other platform | Nothing: the verifier there checks the chain with the system's authorities and is given no CRL. | Not applicable. |

- A certificate validated against `with_extra_root_certificates` is checked as the platform checks one it trusts itself.
- A certificate validated against `with_root_certificates` is not checked for revocation on any platform.
- A certificate trusted by its fingerprint is not checked either, not even against a stapled response the server presents, since a fingerprint names no authority to ask.

## Mutual TLS

A server whose operator requires client certificates asks for one during the handshake. `Config::with_client_certificate` presents one beside the fingerprint or the authority. The quickstart's server asks for none, so to try this, make a certificate and its key in your project folder with rcgen, which makes certificates for Rust's TLS stack:

```shell
cargo add rcgen
```

This program writes a key and a certificate over it as `client-key.pem` and `client.pem`:

```rust title="src/main.rs"
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let key = rcgen::KeyPair::generate()?;
    let certificate =
        rcgen::CertificateParams::new(vec!["shop-app".to_owned()])?.self_signed(&key)?;
    std::fs::write("client.pem", certificate.pem())?;
    std::fs::write("client-key.pem", key.serialize_pem())?;
    println!("wrote client.pem and client-key.pem");
    Ok(())
}
```

It prints:

```text
wrote client.pem and client-key.pem
```

`ClientCertificate::from_pem` reads a chain, leaf first, and its private key, here from `client.pem` and `client-key.pem`:

```rust title="src/main.rs"
use std::env;

use mnemic::{ClientCertificate, Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let certificate = ClientCertificate::from_pem(
        &std::fs::read("client.pem")?,
        &std::fs::read("client-key.pem")?,
    )?;
    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_client_certificate(certificate);

    let shop = Connection::connect_with(&config).await?;
    println!("connected with client.pem: {}", shop.is_open());
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
connected with client.pem: true
```

A server that asks for no client certificate never sees it. To present the certificate a server's operator issued, keep it and its key in these files ([mutual TLS](../../security.md#mutual-tls)).

## Credentials outside the URL

A password in the URL ends up wherever the URL is kept. `Config::with_credentials` takes the credentials instead, here the password from `SHOP_DB_PASSWORD`. Set it to the password of the user `MNEMIC_URL` names:

```bash no-run
export SHOP_DB_PASSWORD=<password>
```

```powershell no-run
$env:SHOP_DB_PASSWORD = "<password>"
```

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let password = env::var("SHOP_DB_PASSWORD")?;
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let user = config.user().unwrap_or("sa").to_owned();
    let config = config.with_credentials(&user, &password);
    println!(
        "Debug shows the password: {}",
        format!("{config:?}").contains(&password)
    );

    let shop = Connection::connect_with(&config).await?;
    println!("signed in as {user}");
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
Debug shows the password: false
signed in as sa
```

With the password apart, the URL needs none, such as `tcps://sa@localhost:5150/shop?fingerprint=<fingerprint>`. `Config`'s `Debug` writes no password.

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). `Config::with_session_parameter` gives one, a name and a value:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?
        .with_session_parameter("slow_query_threshold", "250ms");
    let shop = Connection::connect_with(&config).await?;

    let shown = shop.execute("SHOW slow_query_threshold").await?;
    let row = &shown.rows()[0];
    println!(
        "slow_query_threshold is {}, from {}",
        row.get::<String>("Value")?,
        row.get::<String>("Source")?
    );
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the connect gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `with_optional_session_parameter(name, value)` gives an optional parameter, and either replaces a parameter of the same name. A database that does not have an optional parameter, or refuses its value, skips it. A required one fails the connect with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object) or [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value).
- A URL gives required ones as `set.` query parameters, such as `?set.slow_query_threshold=250ms`, percent-encoded as a database name is. `Config::parse` puts them in the `Config`, where a program changes them as it changes the URL's database.
- Two names that differ only in case are the same parameter. A name given twice, an empty name, a name over 127 bytes, a value over 4,096 bytes and more than 64 parameters are refused before a socket opens. So is a name with a character other than an ASCII letter, a digit, `_` and `.`.
- A server that predates session parameters at connect fails a connect that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- A `PoolConfig`'s `Config` gives them to every connection of its pool ([the pool](pooling.md#session-parameters)).
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A URL without a database opens a connection to the server itself, whose `database()` is empty. It runs the statements that act on the server, such as listing its databases:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let shop = config.database().to_owned();
    let server = Connection::connect_with(&config.with_database("")).await?;

    let mut databases = server.query("LIST DATABASE").await?;
    let mut found = false;
    while let Some(database) = databases.next().await {
        found |= database?.get::<String>("Name")? == shop;
    }
    println!(
        "server-level: {}, lists the URL's database: {found}",
        server.database().is_empty()
    );
    server.close().await?;
    Ok(())
}
```

It prints:

```text
server-level: true, lists the URL's database: true
```

`with_database("")` drops the URL's database. A database of [white space](../../Protocol/framing.md#white-space) alone, including a no-break space or an ideographic space, opens none either. Any other database is sent as the URL decodes it, with the white space around a name kept.

## Timeouts and the heartbeat

| `Config` method | What it bounds | Default |
|---|---|---|
| `with_connect_timeout` | Resolving the host and opening the TCP connection, every address tried within it. | 5 seconds |
| `with_tls_handshake_timeout` | The TLS handshake. | 10 seconds |
| `with_connect_answer_timeout` | The server's answer to the sign-in. | 30 seconds |
| `with_heartbeat_interval` | A connection that sent nothing for this long sends a ping, which keeps it inside the server's idle limit. `None` turns that off. | 20 seconds |
| `with_cancel_grace` | How long a cancelled statement's answer may take ([cancellation](cancellation.md)). | 5 seconds |
| `with_cancelled_rows_bytes` | The rows a cancelled statement holds until its answer ends ([cancellation](cancellation.md)). | 1 MiB |
| `with_row_buffer_bytes` | The rows a query holds unread before the connection stops reading ([streaming rows](queries.md#streaming-rows)). | 4 MiB |

- A timeout that passes fails the connection with an `Error::Connection` that names it and whose `is_timeout()` holds, and closes it. A Connect whose answer is late is not waited for, and the server closes its side once its own authentication deadline passes.
- The blocking API looks a host's name up on a thread of its own, since the standard library's resolver takes no timeout. It stops waiting when the connect timeout passes, and a lookup still running then finishes on that thread, its answer dropped.
- `ping()` sends a ping on demand and returns the round trip.
- The socket is opened with `TCP_NODELAY` and the operating system's keep-alive.

## The blocking API

`mnemic::blocking::Connection` connects from the same URLs and `Config`s, with the same certificates, timeouts and heartbeat. It has the same methods, each returning once its answer arrived, and its rows are an `Iterator`:

```rust title="src/main.rs"
use std::env;

use mnemic::blocking::Connection;
use mnemic::{Decimal, mql};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?)?;

    let limit = Decimal::from(1000);
    for product in shop.query(mql!(
        "FROM [Shop].[Products]
         WHERE [Price] < {limit}
         ORDER BY [Sku]
         SELECT [Sku], [Price]"
    ))? {
        let product = product?;
        println!(
            "{}: {}",
            product.get::<String>("Sku")?,
            product.get::<Decimal>("Price")?
        );
    }
    shop.close()?;
    Ok(())
}
```

It prints:

```text
CMP-1102: 690
HOM-3001: 540
HOM-3002: 290
```

- It reads the socket on a thread of its own, which also sends the heartbeat and runs the timeouts. Each statement is written by the thread that sends it, and it starts no async runtime.
- A blocking `Connection` clones cheaply and is shared between threads the way an async one is shared between tasks.
- The async API never blocks a runtime's thread, so either fits where the other does not.

## Closing

- `close()` closes a connection, and dropping the last handle of a `Connection` closes it as well. Closing fails the statements still awaiting their answers, and the server rolls back what the session left open, so read every answer you need first.
- `is_open()` says whether the connection is still open. A connection that failed, by a timeout, a broken frame or the server ending the session, is closed for good, and every later call fails with the error that ended it.
- `reset()` keeps the connection and returns its session to the state a new connection has. It rolls back a transaction or a migration, ends subscriptions, clears what `SET` changed and returns the database's schema level. A reset the server refuses closes the connection.
- `session_state()` and `holds_session_state()` say what the session holds, as the server last reported it.

## See also

- [Sessions](../../MqlReference/connecting.md) — what a connection's session holds, and request options
- [Client conventions](../conventions.md#connection-urls) — the URL grammar every client reads
- [Security](../../security.md) — TLS on the server and its certificate fingerprints
- [The pool](pooling.md) — connections leased for one unit of work
