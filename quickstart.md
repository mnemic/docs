# Quickstart

Start a Mnemic server on your machine and run a first program against it in your language, in about five minutes.

## Before you start

- Docker, which runs the server's Linux image on Linux, macOS or Windows.
- A terminal with bash, or PowerShell on Windows. Each step shows both.
- The runtime of your language, which its guide names under *Before you start*.

<a id="server-container"></a>

## 1. Start the server

Start the server in a container. `sa` is the server's built-in administrator, and these steps give it the password `change-this-local-password`:

```bash
docker run -d \
  --name mnemic \
  -p 127.0.0.1:5150:5150 \
  -p 127.0.0.1:5152:5152 \
  -v mnemic-data:/data \
  -e MNEMIC_ROOT_PASSWORD=change-this-local-password \
  ghcr.io/mnemic/mnemic:1
```

```powershell
docker run -d `
  --name mnemic `
  -p 127.0.0.1:5150:5150 `
  -p 127.0.0.1:5152:5152 `
  -v mnemic-data:/data `
  -e MNEMIC_ROOT_PASSWORD=change-this-local-password `
  ghcr.io/mnemic/mnemic:1
```

Docker prints the new container's id. The server keeps its databases in the `mnemic-data` volume and encrypts every connection with TLS, under a certificate it makes for itself. It listens for clients on port 5150 and serves Studio on port 5152, both on 127.0.0.1, so only your machine reaches them.

If port 5150 or 5152 is taken on your machine, change the middle number of its `-p` flag, which is the port on your machine, such as `127.0.0.1:5160:5150`. Then use the new port in place of 5150 in step 3's URL, or in place of 5152 in Studio's address ([Studio](#studio)).

`ghcr.io/mnemic/mnemic:1` is the newest release of Mnemic 1, which keeps the [1.x compatibility promise](compatibility.md#compatibility-within-1x). `docker stop mnemic` stops the server, and `docker start mnemic` starts it again with its databases. [Installation](installation.md#run-the-server) covers a compose file, a password kept in a secret and a certificate of your own.

## 2. Print the certificate fingerprint

No authority vouches for the server's own certificate, so clients trust it by its fingerprint instead: the SHA-256 of the certificate's public key, which the server logs at every start. Print it:

```bash
docker logs mnemic 2>&1 | grep -o "certificate fingerprint [0-9A-F]\{64\}" | tail -n 1
```

```powershell
(docker logs mnemic 2>&1 |
  Select-String -CaseSensitive "certificate fingerprint [0-9A-F]{64}").Matches[-1].Value
```

The fingerprint is the 64 hexadecimal digits after the words `certificate fingerprint`. It prints:

```text
certificate fingerprint <fingerprint>
```

If the command prints nothing or fails, the server is still starting: run it again in a few seconds. The fingerprint stays the same when the server renews its certificate ([certificate fingerprints](security.md#certificate-fingerprints)).

## 3. Set MNEMIC_URL

Every guide's programs read the server's address, the user and password, the database and the fingerprint from one environment variable, `MNEMIC_URL`. Set it in the terminal you will run them from. These commands take the fingerprint from the line step 2 prints:

```bash
line=$(docker logs mnemic 2>&1 | grep -o "certificate fingerprint [0-9A-F]\{64\}" | tail -n 1)
fingerprint=${line#certificate fingerprint }
url="tcps://sa:change-this-local-password@localhost:5150/shop"
export MNEMIC_URL="$url?fingerprint=$fingerprint"
echo "$MNEMIC_URL"
```

```powershell
$line = (docker logs mnemic 2>&1 |
  Select-String -CaseSensitive "certificate fingerprint [0-9A-F]{64}").Matches[-1].Value
$fingerprint = $line.Replace("certificate fingerprint ", "")
$url = "tcps://sa:change-this-local-password@localhost:5150/shop"
$env:MNEMIC_URL = "${url}?fingerprint=$fingerprint"
$env:MNEMIC_URL
```

The last line shows `MNEMIC_URL`, with the server's fingerprint at its end. It prints:

```text
tcps://sa:change-this-local-password@localhost:5150/shop?fingerprint=<fingerprint>
```

The URL connects as `sa` to the database `shop`, which the first connection creates, and trusts the certificate whose fingerprint it names ([connection URLs](Clients/conventions.md#connection-urls)). An application of your own connects as a user with only the roles it needs ([create an application user](operations.md#create-an-application-user)).

<a id="a-first-program"></a>

## 4. Run a first program in your language

Pick your language. Its guide installs the client, creates the collections of the [sample database](MqlReference/sample-database.md) in `shop`, and runs a first program that reads `MNEMIC_URL`:

- [.NET](Clients/DotNet/README.md#install)
- [TypeScript](Clients/TypeScript/README.md#install)
- [Python](Clients/Python/README.md#install)
- [Go](Clients/Go/README.md#install)
- [Java](Clients/Java/README.md#install)
- [Rust](Clients/Rust/README.md#install)
- [PHP](Clients/PHP/README.md#install)

Run the guide's commands in the terminal where you set `MNEMIC_URL`. In a new terminal, run step 3 again first.

### Remote .NET

The .NET client's [first program](Clients/DotNet/README.md#a-first-program) connects to this server by `MNEMIC_URL`, as the other six clients' programs do.

### Embedded .NET

A .NET application on Windows x64 can instead run the database engine in its own process, on a file and with no server ([embedded databases](Clients/DotNet/embedded.md)).

## Run statements by hand

Type MQL statements and read their answers without writing a program, in the shell or in Studio. Both come with the server.

### The shell

The shell, `mnemic-shell`, runs in the server's container, where it signs in as `sa` with no URL and no password. Start a session, and end it with `\q`:

```bash no-run
docker exec -it mnemic mnemic-shell
```

Or run one statement and exit, such as `LIST DATABASE`, which lists the databases:

```bash
docker exec mnemic mnemic-shell -c "LIST DATABASE"
```

```powershell
docker exec mnemic mnemic-shell -c "LIST DATABASE"
```

It prints:

```text
 Name
------
...
```

Once your first program has run, `shop` is one of the rows. [The shell](shell.md) covers its options, its meta-commands and scripts.

### Studio

Studio runs statements and shows their results, your documents and the schema in a browser. Open `https://127.0.0.1:5152`. The browser warns that it does not trust the certificate, because the server made it for itself. [Open the Studio the server serves](studio.md#open-the-studio-the-server-serves) shows how to check it against the fingerprint from step 2. Then choose **Connect** and sign in as `sa` with the password from step 1 ([connect to a server](studio.md#connect-to-a-server)).

Studio also runs as a Windows desktop application: download and run its Setup, [`MnemicStudio-win-Setup.exe`](https://downloads.mnemic.io/studio/MnemicStudio-win-Setup.exe) ([get Studio](studio.md#get-studio)). To connect it to this server, choose **Connect** and paste the URL that step 3 printed into **Connection URL** ([in the desktop application](studio.md#in-the-desktop-application)).

## If something goes wrong

[First program problems](troubleshooting.md#first-program-problems) lists the messages a first program can meet, such as a certificate it does not trust, with the fix for each.

> [!CAUTION]
> Starting over deletes every database the server keeps, and every backup it wrote to `/backups`.

To start over, stop the container and remove it with both of its volumes, then begin again at step 1. `--volumes` removes the volume that Docker made for `/backups`, and the last command removes `mnemic-data`. The same commands run in PowerShell:

```bash
docker stop mnemic
docker rm --volumes mnemic
docker volume rm mnemic-data
```

## Next steps

- [A tour of MQL](MqlReference/tour.md) — learn the language by building a small bookshop database, statement by statement.
- [The sample database](MqlReference/sample-database.md) — see what `shop` holds and which examples use it.
- [Create an application user](operations.md#create-an-application-user) — give your application a user with only the roles it needs.
- [Installation](installation.md) — run the server with a compose file, secrets and a certificate of your own.
- [Security](security.md) — what changes a fingerprint, mutual TLS and encryption at rest.
