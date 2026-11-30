# The protocol core

Drive the client's core, `mnemic.io/go/protocol`, over a transport of your own, such as a proxy or a test harness.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Drive the core over a socket

`mnemic.io/go/protocol` is the client's core without sockets, goroutines or clocks. Its `protocol.Conn` keeps every rule of the [protocol](../../Protocol/README.md) for one connection:

- its request identifiers, and the window of requests awaiting their answers;
- the answers each request expects, and their order;
- the session state and the schema level;
- the routing of pushes, and the faults that end a connection.

`mnemic.Conn` is that core with a socket, a reader, a writer and a heartbeat around it. A program with a transport of its own calls `Connect`, `Execute`, `Cancel`, `Reset` and `Ping`. It writes what `TakeOutgoing` hands out, and feeds what it reads to `Receive`, the end of the stream to `ReceiveEnd` and a failure of its transport to `ConnectionLost`. It acts on what `TakeEvents` reports: each event is a frame the server sent, or the end of a request or of the connection.

This program opens its own TLS connection to the server `MNEMIC_URL` names, trusts the server by the URL's fingerprint, and runs a query through the core:

```go title="main.go"
package main

import (
	"crypto/sha256"
	"crypto/tls"
	"errors"
	"fmt"
	"log"
	"net"
	"os"
	"strconv"
	"time"

	mnemic "mnemic.io/go"
	"mnemic.io/go/protocol"
)

// trust checks the server's certificate as the client does for a fingerprint: the SHA-256 of its
// subjectPublicKeyInfo, while the current time lies within its validity period.
func trust(fingerprint string) func(tls.ConnectionState) error {
	return func(state tls.ConnectionState) error {
		want, err := mnemic.ParseFingerprint(fingerprint)
		if err != nil {
			return err
		}
		certificate := state.PeerCertificates[0]
		if sha256.Sum256(certificate.RawSubjectPublicKeyInfo) != want {
			return errors.New("the server's certificate does not have the fingerprint")
		}
		if now := time.Now(); now.Before(certificate.NotBefore) || now.After(certificate.NotAfter) {
			return errors.New("the server's certificate is outside its validity period")
		}
		return nil
	}
}

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	stream, err := net.Dial("tcp", net.JoinHostPort(cfg.Host, strconv.Itoa(cfg.Port)))
	if err != nil {
		log.Fatal(err)
	}
	if cfg.TLS {
		settings := &tls.Config{ServerName: cfg.Host, MinVersion: tls.VersionTLS12}
		if cfg.CertificateFingerprint != "" {
			settings.InsecureSkipVerify = true
			settings.VerifyConnection = trust(cfg.CertificateFingerprint)
		}
		stream = tls.Client(stream, settings)
	}
	defer stream.Close()

	session := protocol.NewConn(protocol.Options{})
	buffer := make([]byte, 64*1024)
	// next writes what the core has to send, then reads what the server sends until the core
	// reports something.
	next := func() []protocol.Event {
		for {
			if out := session.TakeOutgoing(); len(out) > 0 {
				if _, err := stream.Write(out); err != nil {
					log.Fatal(err)
				}
			}
			if events := session.TakeEvents(); len(events) > 0 {
				return events
			}
			n, err := stream.Read(buffer)
			if err != nil {
				log.Fatal(err)
			}
			session.Receive(buffer[:n])
		}
	}

	if _, err := session.Connect(cfg.Database, cfg.User, cfg.Password); err != nil {
		log.Fatal(err)
	}
	for connected := false; !connected; {
		for _, event := range next() {
			switch e := event.(type) {
			case protocol.ConnectOk:
				connected = true
			case protocol.ErrorReceived:
				log.Fatal(e.Frame.Err())
			}
		}
	}
	fmt.Println("schema level", session.SchemaLevel())

	query, err := session.Execute(protocol.ExecuteMql{
		MQL: `FROM [Shop].[Products]
			WHERE [Price] >= @minimum
			ORDER BY [Sku]
			SELECT [Sku], [Price]`,
		Params: []protocol.Parameter{{Name: "minimum", Value: protocol.DecimalFromInt64(1000)}},
	})
	if err != nil {
		log.Fatal(err)
	}
	for ended := false; !ended; {
		for _, event := range next() {
			switch e := event.(type) {
			case protocol.RowReceived:
				sku, _ := e.Row.Get("Sku")
				price, _ := e.Row.Get("Price")
				fmt.Println(sku, price)
			case protocol.ResultEnded:
				ended = e.End.RequestID == query
			case protocol.ErrorReceived:
				log.Fatal(e.Frame.Err())
			}
		}
	}
}
```

It prints:

```text
schema level <n>
CMP-1101 1490
ELE-2001 2490
```

A transport of your own takes on what `mnemic.Conn` does for a connection, including checking the server's certificate, as `trust` does here ([a server's own certificate](connecting.md#a-servers-own-certificate)). It also keeps the connection inside the server's idle limit with `Ping` ([heartbeat](../../Protocol/connection.md#heartbeat)).

## What the core does

The core checks a statement before it queues it, as the client does, and holds a statement back while the window is full, writing it once an answer makes room. It decodes each row by its result's schema. Its failures are the client's [error types](errors.md), `protocol.ServerError` being `mnemic.Error`. A frame that breaks the protocol faults the connection, failing every request still awaiting its answer.

The package also holds what the core is made of, for a tool that reads or writes frames itself:

- the frames' builders and parsers, such as `AppendExecuteMql` and `ParseResultEnd`;
- the frame reader that cuts a stream into frames;
- the result-schema and row decoders;
- the value types the root package names, such as `protocol.Decimal`;
- `FoldCase` and `SameName`, which compare names as MQL does.

## See also

- [Protocol](../../Protocol/README.md) — the frames and rules the core keeps
- [Connecting](connecting.md) — what `mnemic.Conn` does over its own socket
- [Errors](errors.md) — the error types the core reports
