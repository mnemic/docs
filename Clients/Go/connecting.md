# Connecting

Connect to a Mnemic server from a URL, and choose how the client trusts the server's certificate.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

`mnemic.Connect` opens a connection from a URL, here the one `MNEMIC_URL` holds, and `Close` ends it:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	fmt.Println("connected at schema level", shop.SchemaLevel())
}
```

It prints:

```text
connected at schema level 1
```

A connection is one session on the server ([one connection, one session](#one-connection-one-session)). `SchemaLevel` is the level its database's migrations reached ([schema levels](codegen.md#schema-levels)).

## The connection URL

`mnemic.Connect` opens a connection from a URL, and `mnemic.ConnectConfig` from a `*mnemic.Config`, which holds what a URL names and the options no URL carries. A URL names the server, the user, the database and, for a server's own certificate, its fingerprint:

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

`mnemic.ParseConfig` reads a URL into a `Config` without connecting:

```go title="main.go"
package main

import (
	"fmt"
	"log"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig("tcps://app:app-password@db.example.com:5150/shop")
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(cfg.Host, cfg.Port, cfg.User, cfg.Database, cfg.TLS)
}
```

It prints:

```text
db.example.com 5150 app shop true
```

- `tcps` connects over TLS 1.2 or 1.3. `tcp` connects without TLS, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The port is `5150` when the URL names none, the port a server listens on unless its operator chose another.
- The database is the one the connection opens. A connection as `sa` to a database the server does not have creates it. Any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- The host is a name, an IPv4 address or an IPv6 address in brackets, such as `[::1]`. The client tries every address a name resolves to, IPv6 and IPv4 taking turns, and starts the next one when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used.
- The user name, when the URL has user information, is never empty. A URL without user information leaves the credentials to the `Config`.
- The query, on a `tcps://` URL alone, may hold one `fingerprint` parameter: with one server, the fingerprint of the server's certificate, by which the client trusts a server that runs its own certificate ([a server's own certificate](#a-servers-own-certificate)).
- A URL may name several servers that hold the same data, separated by commas, and say with `reads`, `staleness`, `direct` and `group` how to use them ([several servers](several-servers.md#give-the-addresses)).
- On either scheme, `set.` parameters, such as `?set.slow_query_threshold=500ms`, start the session with their values ([session parameters at connect](#session-parameters-at-connect)).
- A user name, password or database name that holds a character a URL reserves, such as a space, `@`, `:`, `/`, `?`, `#` or `%`, is percent-encoded in a URL. The `Config`'s `User`, `Password` and `Database` fields take it as it is.

A URL that breaks the grammar is refused with a `*mnemic.URLError` before anything is sent. Its `Rule` names the rule it breaks, as the conformance kit's `urls.json` names it ([URLs](../../Protocol/connection.md#urls)).

### Details

- An IPv6 host may be written in any of its text forms, such as `[::ffff:192.0.2.1]`, and never with a zone.
- These are refused: a query parameter of another name than `fingerprint`, `reads`, `staleness`, `direct`, `group` and `set.` with a parameter's name, a fingerprint named twice, of another form or on a `tcp://` URL, and a fragment.
- So is a `set.` parameter without `=`, with an empty name, a name over 127 bytes or a value over 4,096 bytes, or named twice without regard to case, and more than 64 of them. So is a `set.` name with a character other than an ASCII letter, a digit, `_` and `.`.
- These are refused too: a second path segment, a second `@`, an empty user name, an empty host or port, a port that is not 1 to 5 ASCII digits and a `%` without two hexadecimal digits behind it.
- Every client reads a URL by the same rules ([connection URLs](../conventions.md#connection-urls)).

## One connection, one session

A `*mnemic.Conn` is one session on the server, and it is safe for concurrent use. The statements of several goroutines are written to it at once and run one after another, in the order they were sent. A transaction, a migration and the settings `SET` makes belong to the session:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"sync"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	collections := []string{"[Shop].[Customers]", "[Shop].[Reviews]"}
	counts := make([][]int64, len(collections))
	errs := make([]error, len(collections))
	var wg sync.WaitGroup
	for i, collection := range collections {
		wg.Go(func() {
			query := "FROM " + collection + `
				SELECT COUNT(*) AS [Count]`
			counts[i], errs[i] = mnemic.QueryAs[int64](ctx, shop, query)
		})
	}
	wg.Wait()
	if err := errors.Join(errs...); err != nil {
		log.Fatal(err)
	}
	fmt.Println(counts)
}
```

It prints:

```text
[[3] [3]]
```

To run many units of work side by side on the server, lease connections from a [pool](pooling.md) instead.

`ParseConfig` and `ConnectConfig` change a connection's options before it opens. This program sets a longer connect timeout ([timeouts and the heartbeat](#timeouts-and-the-heartbeat)):

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"time"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.ConnectTimeout = 10 * time.Second

	shop, err := mnemic.ConnectConfig(context.Background(), cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	fmt.Println("schema level", shop.SchemaLevel())
}
```

It prints:

```text
schema level 1
```

## A certificate an authority issued

The client accepts the server's certificate when an authority the system trusts issued it for the host name in the URL, as a browser does. It sends that host as the TLS server name. A host that is an IP address sends none, and the certificate must name that address.

To trust another authority, give the `Config` a `TLSConfig` whose `RootCAs` hold it. The quickstart's server signed its own certificate, so that certificate is its own authority. To try this against it, save the certificate as `authority.pem`. This program takes it from the server, and keeps it only when its key has the fingerprint `MNEMIC_URL` carries:

```go title="main.go"
package main

import (
	"crypto/sha256"
	"crypto/tls"
	"encoding/pem"
	"errors"
	"fmt"
	"log"
	"net"
	"os"
	"strconv"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	fingerprint, err := mnemic.ParseFingerprint(cfg.CertificateFingerprint)
	if err != nil {
		log.Fatal(err)
	}
	// The fingerprint vouches for the certificate, so the handshake checks it in place of an
	// authority, and keeps the certificate it checked.
	var certificate []byte
	settings := &tls.Config{
		InsecureSkipVerify: true,
		VerifyConnection: func(state tls.ConnectionState) error {
			leaf := state.PeerCertificates[0]
			if sha256.Sum256(leaf.RawSubjectPublicKeyInfo) != fingerprint {
				return errors.New("the server's certificate does not have the fingerprint")
			}
			certificate = leaf.Raw
			return nil
		},
	}
	address := net.JoinHostPort(cfg.Host, strconv.Itoa(cfg.Port))
	stream, err := tls.Dial("tcp", address, settings)
	if err != nil {
		log.Fatal(err)
	}
	stream.Close()

	saved := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: certificate})
	if err := os.WriteFile("authority.pem", saved, 0o644); err != nil {
		log.Fatal(err)
	}
	fmt.Println("saved the server's certificate as authority.pem")
}
```

It prints:

```text
saved the server's certificate as authority.pem
```

A fingerprint cannot stand beside `RootCAs` ([a server's own certificate](#a-servers-own-certificate)), and the URL of a server whose certificate an authority issued carries none. So this program cuts `?fingerprint=` off `MNEMIC_URL`, and trusts the server by `authority.pem`:

```go title="main.go"
package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"log"
	"os"
	"strings"

	mnemic "mnemic.io/go"
)

func main() {
	authority, err := os.ReadFile("authority.pem")
	if err != nil {
		log.Fatal(err)
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(authority) {
		log.Fatal("authority.pem holds no certificate")
	}
	url, _, _ := strings.Cut(os.Getenv("MNEMIC_URL"), "?")
	cfg, err := mnemic.ParseConfig(url)
	if err != nil {
		log.Fatal(err)
	}
	cfg.TLSConfig = &tls.Config{RootCAs: roots}

	shop, err := mnemic.ConnectConfig(context.Background(), cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	fmt.Println("trusted by its authority")
}
```

It prints:

```text
trusted by its authority
```

A server that answers to another name than the URL's host takes that name in the `TLSConfig`'s `ServerName`. A `TLSConfig` that allows a version below TLS 1.2 is refused before a socket opens. So is one that skips verifying the server with no fingerprint and no verification of its own.

## A server's own certificate

A server given no certificate makes a self-signed one on its first start, keeps it with its data and logs its fingerprint at every start, in a log row whose message begins `TLS enabled — certificate fingerprint`. No authority vouches for the certificate, so the client trusts it by that fingerprint, given in the URL, as the quickstart's `MNEMIC_URL` gives it:

```text
tcps://sa:change-this-local-password@localhost:5150/shop?fingerprint=<fingerprint>
```

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	if err := shop.Ping(ctx); err != nil {
		log.Fatal(err)
	}
	fmt.Println("trusted by its fingerprint")
}
```

It prints:

```text
trusted by its fingerprint
```

The fingerprint is the SHA-256 of the certificate's public key, taken from the certificate's own `subjectPublicKeyInfo` bytes. It takes the place of the authority and the host name. The client accepts the certificate with that fingerprint and no other, while the current time lies within the certificate's validity period ([revocation](#revocation)). The host in the URL is still the server name the client sends.

`ParseConfig` puts the URL's fingerprint into the `Config`'s `CertificateFingerprint`, in its canonical text. To keep the fingerprint apart from the URL, set that field instead:

```go title="main.go"
package main

import (
	"fmt"
	"log"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig("tcps://app:app-password@db.example.com:5150/shop" +
		"?fingerprint=9f:86:d0:81:88:4c:7d:65:9a:2f:ea:a0:c5:5a:d0:15" +
		":a3:bf:4f:1b:2b:0b:82:2c:d1:5d:6c:15:b0:f0:0a:08")
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(cfg.CertificateFingerprint)

	own, err := mnemic.ParseConfig("tcps://app:app-password@db.example.com:5150/shop")
	if err != nil {
		log.Fatal(err)
	}
	own.CertificateFingerprint = cfg.CertificateFingerprint
	fmt.Println(own.CertificateFingerprint == cfg.CertificateFingerprint)
}
```

It prints:

```text
9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08
true
```

### Details

- A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs, in the URL and in the field. `mnemic.ParseFingerprint` reads one the same way.
- A fingerprint of another form is refused before a socket opens, in a URL with a `*mnemic.URLError` whose `Rule` is `fingerprint`.
- A certificate without that fingerprint, or outside its validity period, fails the connection with a `*mnemic.FingerprintError` before the client sends its password.
- Give the fingerprint in the URL or in the field, or the same bytes in both. A field that names other bytes than the URL's is refused before a socket opens.
- Clearing the field leaves the URL's fingerprint in force. To connect without a fingerprint, parse a URL without one.
- A `TLSConfig` that sets `Time` gives the clock the validity period is checked by, as it does for a certificate an authority issued.

The fingerprint takes the place of every check a `TLSConfig` makes of the server's certificate. A fingerprint beside a `TLSConfig` that sets one of these is refused before a socket opens:

- `RootCAs`, since the fingerprint trusts one key in place of every authority;
- `VerifyConnection` or `VerifyPeerCertificate`, since each would decide alone which certificate to trust.

The server renews its certificate before it expires over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).

## Certificate keys

To connect from Go, give the server a certificate over one of these keys. Every Go release the client supports uses them:

- RSA of 1024 to 8192 bits
- ECDSA on P-256, P-384 or P-521
- Ed25519

The server's own certificate always holds such a key. Go also reads an ECDSA key on P-224, but TLS 1.3 has no signature scheme for that curve, so give the server a key on one of the other three.

Go's TLS library refuses a certificate whose key it cannot use, even when the fingerprint names that key. It refuses most such keys as it reads the certificates the server presents, and an RSA key of fewer than 1024 bits when it checks the server's signature. The connection then fails with Go's own error, never a `*mnemic.FingerprintError`:

| The certificate's key | Go reports |
|---|---|
| RSA written without the NULL parameters of its algorithm | `tls: failed to parse certificate from server: x509: RSA key missing NULL parameters` |
| RSA of more than 8192 bits | `tls: server sent certificate containing RSA key larger than 8192 bits` |
| RSA of fewer than 1024 bits | `tls: invalid signature by the server certificate: crypto/rsa: <n>-bit keys are insecure (see https://go.dev/pkg/crypto/rsa#hdr-Minimum_key_size)` |
| ECDSA on a curve given by its explicit parameters | `tls: failed to parse certificate from server: x509: invalid ECDSA parameters` |
| ECDSA on a named curve other than P-224, P-256, P-384 and P-521, such as secp256k1 or brainpoolP256r1 | `tls: failed to parse certificate from server: x509: unsupported elliptic curve` |
| RSASSA-PSS | `tls: server's certificate contains an unsupported type of public key: <nil>` |

In the message for a small RSA key, `<n>` is the key's size in bits.

## Revocation

Go's standard library checks no revocation on any platform Go runs on: neither a certificate revocation list nor OCSP nor a stapled OCSP answer. The client takes no dependency that would, so it checks none. No revocation status refuses a certificate, and a status that cannot be determined changes nothing. A certificate trusted by its fingerprint and one an authority issued are checked only by their fingerprint or their chain, and by their validity period.

## Mutual TLS

A server whose operator requires client certificates asks for one during the handshake. The client presents the certificates of its `TLSConfig`, beside the fingerprint or the authority. The quickstart's server asks for none, so to try this, make a certificate and its key with `generate_cert.go`, which every Go installation holds in the source of `crypto/tls`. The command is the same in bash and PowerShell, and writes `cert.pem` and `key.pem`:

```shell
go run "$(go env GOROOT)/src/crypto/tls/generate_cert.go" --host shop-app
```

This program presents them:

```go title="main.go"
package main

import (
	"context"
	"crypto/tls"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	certificate, err := tls.LoadX509KeyPair("cert.pem", "key.pem")
	if err != nil {
		log.Fatal(err)
	}
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.TLSConfig = &tls.Config{Certificates: []tls.Certificate{certificate}}

	shop, err := mnemic.ConnectConfig(context.Background(), cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	fmt.Println("connected, with a client certificate to present")
}
```

It prints:

```text
connected, with a client certificate to present
```

A server that asks for no certificate never sees the client's. To present the certificate a server's operator issued, keep it and its key in these files ([mutual TLS](../../security.md#mutual-tls)).

## Credentials outside the URL

A password in the URL ends up wherever the URL is kept. The `Config`'s `User` and `Password` take the credentials instead, here from variables of their own. Set them to the quickstart's user and password:

```bash
export SHOP_DB_USER=sa
export SHOP_DB_PASSWORD=change-this-local-password
```

```powershell
$env:SHOP_DB_USER = "sa"
$env:SHOP_DB_PASSWORD = "change-this-local-password"
```

`MNEMIC_URL` then needs no user information, as in `tcps://localhost:5150/shop?fingerprint=<fingerprint>`, and the fields take the place of any it has:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.User = os.Getenv("SHOP_DB_USER")
	cfg.Password = os.Getenv("SHOP_DB_PASSWORD")

	shop, err := mnemic.ConnectConfig(context.Background(), cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	fmt.Println("signed in")
}
```

It prints:

```text
signed in
```

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). Give them in the `Config`'s `SessionParameters`, each a `mnemic.SessionParameter` with a `Name` and a `Value`:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.SessionParameters = append(cfg.SessionParameters,
		mnemic.SessionParameter{Name: "slow_query_threshold", Value: "250ms"})

	ctx := context.Background()
	shop, err := mnemic.ConnectConfig(ctx, cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	rows, err := shop.Query(ctx, "SHOW slow_query_threshold")
	if err != nil {
		log.Fatal(err)
	}
	for row, err := range rows.All() {
		if err != nil {
			log.Fatal(err)
		}
		value, _ := row.Get("Value")
		source, _ := row.Get("Source")
		fmt.Printf("slow_query_threshold is %v, from %v\n", value, source)
	}
}
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the connect gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `Optional: true` gives an optional parameter. A database that does not have an optional parameter, or refuses its value, skips it. A required one fails the connect with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object) or [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value).
- A URL gives required ones as `set.` query parameters, such as `?set.slow_query_threshold=250ms`, percent-encoded as a database name is. `ParseConfig` puts them in `SessionParameters`, where a program changes them as it changes the URL's database.
- Two names that differ only in case are the same parameter. A name given twice, an empty name, a name over 127 bytes, a value over 4,096 bytes and more than 64 parameters are refused before a socket opens. So is a name with a character other than an ASCII letter, a digit, `_` and `.`.
- A server that predates session parameters at connect fails a connect that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- A `PoolConfig`'s embedded `Config` gives them to every connection of its pool ([the pool](pooling.md#session-parameters)).
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A connection without a database opens none, and runs the statements that act on the server itself, such as listing its databases. Its URL's path is `/` alone, or its `Config`'s `Database` is empty:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"slices"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	database := cfg.Database
	cfg.Database = ""

	ctx := context.Background()
	server, err := mnemic.ConnectConfig(ctx, cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer server.Close()

	rows, err := server.Query(ctx, "LIST DATABASE")
	if err != nil {
		log.Fatal(err)
	}
	var names []string
	for row, err := range rows.All() {
		if err != nil {
			log.Fatal(err)
		}
		name, _ := row.Get("Name")
		names = append(names, fmt.Sprint(name))
	}
	fmt.Println(slices.Contains(names, database))
}
```

It prints:

```text
true
```

### Details

- A database of [white space](../../Protocol/framing.md#white-space) alone opens no database either. White space is Unicode's White_Space set, which holds a no-break space and an ideographic space too.
- A database that is not blank is sent as it is percent-decoded, including the white space around its name ([connection URLs](../conventions.md#connection-urls)).

## Timeouts and the heartbeat

A connection's `Config` bounds each step of opening it:

| Field | Default | What it bounds |
|---|---|---|
| `ConnectTimeout` | 5 s | Opening the TCP connection: resolving the host's name and trying every address it resolves to. |
| `TLSHandshakeTimeout` | 10 s | The TLS handshake. |
| `ConnectAnswerTimeout` | 30 s | The server's answer to the `Connect`, the server's own authentication deadline, after which the connection closes. |
| `HeartbeatInterval` | 20 s | How long a connection sends nothing before it sends a ping, which keeps it inside the server's idle limit. A negative value turns the ping off. |
| `CancelGrace` | 5 s | How long a cancelled statement's answer may take ([cancellation](cancellation.md)). |

A bound that passes fails the connection with an error for which `errors.Is(err, mnemic.ErrTimeout)` holds. The context `Connect` was given bounds all of it too. `Ping(ctx)` sends a ping on demand, and `DialContext` replaces the dialer that opens the TCP connection, for a proxy or a test.

## What the client asks of the server

Each connection asks its server for every answer the client reads beyond those of the 1.0 releases ([features](../../Protocol/connection.md#features)):

- [`STATEMENT_DRAINED`](../../MqlReference/errors.md#statement_drained) for a statement the database stopped as it drained its statements;
- [`SESSION_ENDED`](../../MqlReference/errors.md#session_ended), with the `Reason`, when a server plugin ends the session;
- the class and code that a lost transaction names, for each of its statements until its `Rollback`;
- the values a server's plugins set on an answer ([statement answers](queries.md#statement-answers)).

A server of the 1.0 releases refuses to be asked, and the client connects to it without asking.

## Closing

`Close()` closes a connection. Closing fails the statements still awaiting their answers, and the server rolls back what the session left open, so read every answer you need first. `Done()` is closed and `Err()` says why once a connection has ended, by `Close` or by a failure.

`Reset(ctx)` keeps the connection and returns its session to the state a new connection has. It rolls back a transaction or a migration, ends subscriptions and clears what `SET` changed.

## See also

- [Sessions](../../MqlReference/connecting.md) — what a session holds, in MQL
- [Connection URLs](../conventions.md#connection-urls) — the URL rules every client shares
- [Certificate fingerprints](../conventions.md#certificate-fingerprints) — how every client trusts a server's own certificate
- [The pool](pooling.md) — connections lent to each unit of work
