# The protocol core

Drive `mnemic.protocol`, the client's core without sockets, threads, tasks or clocks, over a transport of your own, such as a proxy or a test harness.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Drive the core over a socket

`ClientProtocol` keeps every rule of the [protocol](../../Protocol/README.md) for one connection, and `Connection` and `AsyncConnection` are that core with a socket, a reader and a heartbeat around it. A program with a transport of its own drives it:

1. It calls `connect`, `execute`, `cancel`, `reset_session` and `ping`, each of which returns a request's identifier or queues its frame.
2. It writes what `data_to_send` hands out.
3. It feeds what it reads to `receive_data`, the end of the stream to `receive_eof` and a failure of its transport to `connection_lost`.
4. It acts on the events these return, each a frame the server sent or the end of a request or of the connection.

This program opens its own TLS socket to the server `MNEMIC_URL` names. It trusts the server's certificate by the URL's fingerprint, the SHA-256 of the certificate's `subjectPublicKeyInfo`, which it takes from the certificate's DER bytes itself:

```python
import hashlib
import os
import socket
import ssl
import urllib.parse

from mnemic import protocol

url = urllib.parse.urlsplit(os.environ["MNEMIC_URL"])
fingerprint = urllib.parse.parse_qs(url.query)["fingerprint"][0].replace(":", "").upper()


def spki_sha256(certificate: bytes) -> str:
    """The SHA-256 of a DER certificate's subjectPublicKeyInfo, as the server's log prints it."""

    def element(at: int) -> tuple[int, int]:
        """Where the contents of the DER element at `at` start, and where the element ends."""
        size, start = certificate[at + 1], at + 2
        if size & 0x80:
            count = size & 0x7F
            size, start = int.from_bytes(certificate[start : start + count], "big"), start + count
        return start, start + size

    at = element(element(0)[0])[0]  # the contents of the tbsCertificate
    if certificate[at] == 0xA0:  # its version
        at = element(at)[1]
    for _ in range(5):  # its serialNumber, signature, issuer, validity and subject
        at = element(at)[1]
    return hashlib.sha256(certificate[at : element(at)[1]]).hexdigest().upper()


host = url.hostname or ""
context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
context.minimum_version = ssl.TLSVersion.TLSv1_2
context.check_hostname = False
context.verify_mode = ssl.CERT_NONE  # the fingerprint takes the place of an authority
tcp = socket.create_connection((host, url.port or 5150), timeout=10)
stream = context.wrap_socket(tcp, server_hostname=host)
if spki_sha256(stream.getpeercert(binary_form=True) or b"") != fingerprint:
    raise ssl.SSLError("The server's certificate does not have the fingerprint MNEMIC_URL names.")
core = protocol.ClientProtocol()


def answer(request_id: int) -> list[protocol.Event]:
    """Write what the core has to send, then read what the server sends until the answer ends."""
    events: list[protocol.Event] = []
    while True:
        if outgoing := core.data_to_send():
            stream.sendall(outgoing)
        received = stream.recv(65536)
        events += core.receive_data(received) if received else core.receive_eof()
        for event in events:
            if getattr(event, "request_id", None) != request_id:
                continue
            if isinstance(event, protocol.ErrorFrame):
                raise event.to_exception()
            if isinstance(event, protocol.RequestFailed):
                raise event.error
            if isinstance(event, (protocol.ConnectOk, protocol.MqlOk, protocol.ResultEnd)):
                return events


with stream:
    parts = (url.path[1:], url.username, url.password)
    database, user, password = (urllib.parse.unquote(part or "") for part in parts)
    answer(core.connect(database, user, password))
    print("Connected at schema level", core.schema_level)

    statement = """
        FROM [Shop].[Customers]
        WHERE [Country] = @country
        ORDER BY [Id]
        SELECT [Name]
    """
    query = core.execute(statement, {"country": "SE"})
    for event in answer(query):
        if isinstance(event, protocol.RowReceived) and event.request_id == query:
            print(event.row["Name"])
```

It prints:

```text
Connected at schema level <n>
Ada Lindqvist
Chen Wei
```

The client itself also checks the certificate's validity period beside its fingerprint ([a server's own certificate](connecting.md#a-servers-own-certificate)), which a transport of your own does as its own rules say.

## What the core does

- The core checks a statement before it queues it, as the client does, binding its values by [the same rules](values.md#binding-values).
- It holds a request back while the window of requests awaiting their answers is full, and hands its frame out once an answer makes room.
- It keeps the request identifiers, the answers each request expects and their order, the session state, the schema level and the routing of pushes.
- It decodes each row by its result's schema into a `Row`, and its failures are the client's [exceptions](errors.md): an `ErrorFrame`'s `to_exception()` is the `ServerError` of its class.
- A frame that breaks the protocol faults the connection. Every request still awaiting its answer then fails with a `RequestFailed`, and the core ends with `ConnectionClosed`.
- A transport of your own keeps a connection inside the server's idle limit with `ping` ([heartbeat](../../Protocol/connection.md#heartbeat)), and cancels a request with `cancel` ([cancellation](../../Protocol/requests.md#cancellation)).

The package also holds what the core is made of, for a tool that reads or writes frames itself:

- `FrameReader`, which cuts a stream into frames;
- the frame classes, such as `MqlOk`, `ResultEnd` and the pushes;
- `RequestOptions`, `decode_result_schema` and `RowDecoder`;
- `encode_parameters`, `encode_value` and `decode_value`, the parameters' encoding.

## See also

- [Protocol](../../Protocol/README.md) — the frames and rules the core keeps.
- [Connecting](connecting.md) — the client's own transports.
