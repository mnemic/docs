# The protocol core

Drive the client's core over a transport of your own, for a proxy, a test harness or a socket the client does not open.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Drive the core over a socket

`mnemic::protocol`, the crate `mnemic-protocol`, is the client's core without sockets, threads or clocks, and it depends on nothing but the standard library. `mnemic::Connection` and `mnemic::blocking::Connection` are that core with a socket, a reader, timers and a heartbeat around it. This program drives it over a socket of its own, with TLS through rustls. Add rustls and its platform verifier:

```shell
cargo add rustls rustls-platform-verifier
```

The program trusts a server's own certificate by the fingerprint `MNEMIC_URL` gives, and any other by the platform's verifier:

```rust title="src/main.rs"
use std::env;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::sync::Arc;

use mnemic::protocol::{Connect, Connection, Decimal, Event, ExecuteMql, Param, Parameter, Value};
use mnemic::{CertificateFingerprint, Config};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{ClientConfig, ClientConnection, DigitallySignedStruct, SignatureScheme, StreamOwned};
use rustls_platform_verifier::ConfigVerifierExt;

/// Accepts the one certificate whose public key has the trusted fingerprint.
#[derive(Debug)]
struct Fingerprinted {
    trusted: CertificateFingerprint,
    provider: Arc<CryptoProvider>,
}

impl ServerCertVerifier for Fingerprinted {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        match CertificateFingerprint::of_certificate(end_entity) {
            Ok(presented) if presented == self.trusted => Ok(ServerCertVerified::assertion()),
            _ => Err(rustls::Error::General(
                "another certificate fingerprint".into(),
            )),
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls12_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}

/// The TLS configuration of a URL: its fingerprint, or the platform's verifier.
fn tls(config: &Config) -> Result<Arc<ClientConfig>, Box<dyn std::error::Error>> {
    let tls = match config.certificate_fingerprint() {
        Some(trusted) => {
            let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());
            let verifier = Fingerprinted {
                trusted: trusted.clone(),
                provider: provider.clone(),
            };
            ClientConfig::builder_with_provider(provider)
                .with_safe_default_protocol_versions()?
                .dangerous()
                .with_custom_certificate_verifier(Arc::new(verifier))
                .with_no_client_auth()
        }
        None => ClientConfig::with_platform_verifier()?,
    };
    Ok(Arc::new(tls))
}

/// The stream the core's bytes travel over: a socket, or TLS over one.
trait Stream: Read + Write {}

impl<T: Read + Write> Stream for T {}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let socket = TcpStream::connect((config.host(), config.port()))?;
    let mut stream: Box<dyn Stream> = if config.is_tls() {
        let name = ServerName::try_from(config.host().to_owned())?;
        Box::new(StreamOwned::new(
            ClientConnection::new(tls(&config)?, name)?,
            socket,
        ))
    } else {
        Box::new(socket)
    };

    let mut session = Connection::default();
    let mut buffer = vec![0; 64 * 1024];
    // Writes what the core has to send, then reads what the server sends until the core reports
    // something.
    let mut next = |session: &mut Connection| -> std::io::Result<Vec<Event>> {
        loop {
            let out = session.take_outgoing();
            if !out.is_empty() {
                stream.write_all(&out)?;
                stream.flush()?;
            }
            let events = session.take_events();
            if !events.is_empty() {
                return Ok(events);
            }
            match stream.read(&mut buffer)? {
                0 => session.receive_end(),
                n => session.receive(&buffer[..n]),
            }
        }
    };

    let (user, password) = (config.user().unwrap_or(""), config.password().unwrap_or(""));
    session.connect(&Connect {
        parameters: config.session_parameters().to_vec(),
        ..Connect::new(config.database(), user, password)
    })?;
    'connecting: loop {
        for event in next(&mut session)? {
            match event {
                Event::ConnectOk(_) => break 'connecting,
                Event::Error { frame, .. } => return Err(frame.to_error().into()),
                _ => {}
            }
        }
    }

    let query = session.execute(&ExecuteMql {
        mql: "FROM [Shop].[Products]
              WHERE [Price] < @limit
              ORDER BY [Sku]
              SELECT [Sku], [Price]"
            .to_owned(),
        parameters: vec![Parameter::new("limit", Param::Decimal(Decimal::from(1000)))],
        options: Default::default(),
    })?;
    'reading: loop {
        for event in next(&mut session)? {
            match event {
                Event::Row { row, .. } => {
                    if let (Some(Value::String(sku)), Some(Value::Decimal(price))) =
                        (row.get("Sku"), row.get("Price"))
                    {
                        println!("{sku} {price}");
                    }
                }
                Event::ResultEnd { end, .. } if end.request_id == query => break 'reading,
                Event::Error { frame, .. } => return Err(frame.to_error().into()),
                _ => {}
            }
        }
    }
    Ok(())
}
```

It prints:

```text
CMP-1102 690
HOM-3001 540
HOM-3002 290
```

A program with a transport of its own, a proxy or a test harness drives the core:

- It calls `connect`, `execute`, `cancel`, `reset` and `ping`, and writes what `take_outgoing` hands out.
- It feeds what it reads to `receive`, the end of the stream to `receive_end` and a failure of its transport to `connection_lost`.
- It acts on what `take_events` reports, each `Event` a frame the server sent or the end of a request or of the connection.
- It connects with a `Connect`, which asks for every feature the core reads. The core sends one again without what its server does not know, and reports that as `Event::ConnectRepeated`, whose `repeated_as` names the request whose answer is then the connect's.
- It keeps the connection inside the server's idle limit with `ping` ([heartbeat](../../Protocol/connection.md#heartbeat)).

The `Fingerprinted` verifier checks the fingerprint alone. `mnemic::Connection` also checks that the current time lies within the certificate's validity period ([a server's own certificate](connecting.md#a-servers-own-certificate)).

## What the core does

The core's `Connection` keeps every rule of the [protocol](../../Protocol/README.md) for one connection:

- its request identifiers, and the window of requests awaiting their answers
- the answers each request expects and their order
- the session state, the schema level and the routing of pushes
- the faults that end a connection.

The core checks a statement before it queues it, as the client does, and holds a statement back while the window is full, writing it once an answer makes room. It decodes each row by its result's schema:

- It refuses a request it cannot send with a `CommandError`.
- An `Error` event carries the server's error, which `to_error()` makes the `ServerError` that `mnemic::Error::Server` holds.
- A frame that breaks the protocol faults the connection, failing every request still awaiting its answer with `Event::RequestFailed`.

## What else the crate holds

The crate also holds what the core is made of, for a tool that reads or writes frames itself:

- the frames' builders and parsers, such as `encode_execute` and `ResultEnd::parse`, and the `FrameReader` that cuts a stream into frames
- the result-schema and row decoders, and the value types the client names, such as `Decimal` and `DateTime`
- the MQL `Scanner`, `write_name` to bracket a name, and `same_name` and `fold_case` to compare names as MQL does.

## See also

- [Protocol](../../Protocol/README.md) — the frames and rules the core keeps
- [Connecting](connecting.md) — what `mnemic::Connection` adds around the core
- [Client conventions](../conventions.md) — the rules every client follows
