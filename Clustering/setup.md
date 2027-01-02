# Set up a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Turn three empty Linux machines into a running cluster of three servers, one step at a time.

You install the server and the add-on, make the certificates, write the settings, start the servers and check that they work together. What a cluster is and why it has three servers is on [Clusters](README.md). To run the servers in containers instead, read this page first and then [Run a cluster in containers](containers.md).

## Before you start

- **Three machines** with Linux, on x64 or arm64. This page calls them `mnemic-1`, `mnemic-2` and `mnemic-3`. Windows Server 2022 or later can run a server of a cluster too, and macOS cannot.
- **Names that resolve.** Each machine reaches the others by name. `getent hosts mnemic-1 mnemic-2 mnemic-3` prints an address for each of the three, on every machine.
- **Open ports.** Port 5160 from each machine to each other one, and port 5150 from your applications to all three.
- **The .NET 11 runtime with ASP.NET Core** on each machine ([install .NET on Linux](https://learn.microsoft.com/dotnet/core/install/linux)). `dotnet --list-runtimes` lists `Microsoft.AspNetCore.App 11`.
- **A local disk** on each machine, not a network file system.
- **Clocks that agree** to within minutes, as with NTP. Licenses and certificates have dates.
- **The folder you received with Mnemic Enterprise**, and **a license** that grants `cluster` for at least three servers ([licensing](../licensing.md)).
- **One machine with Docker**, to take the server's files out of its image, and **one with OpenSSL** 1.1.1 or later, to make the certificates. The first can be one of the three.

Run the commands as root. Each step says on which machine.

## 1. Install the server and the add-on

1. **On each machine**, make a user for the server and its directories:

   ```sh
   useradd --system \
     --user-group \
     --home-dir /var/lib/mnemic \
     --shell /usr/sbin/nologin \
     mnemic
   install -d \
     -o mnemic \
     -g mnemic \
     -m 0700 \
     /var/lib/mnemic
   install -d \
     -m 0755 \
     /opt/mnemic /etc/mnemic /etc/mnemic/tls
   ```

2. **On the machine with Docker**, take the server's files out of its image. The file `doc/addon.json` in the folder you received names the release the add-on belongs to, as `version` under `server`. Write it in place of `<version>`, since the add-on does not start in an older server:

   ```sh
   docker create \
     --name mnemic-files \
     ghcr.io/mnemic/mnemic:<version>
   docker cp mnemic-files:/app/. /opt/mnemic
   docker rm \
     --volumes \
     mnemic-files
   ```

   Then copy `/opt/mnemic` to the other machines. The files are the same for x64 and arm64.

3. **On each machine**, copy every file of the add-on's `plugins` folder into the server's, beside the files that are there:

   ```sh
   cp <folder-you-received>/plugins/* /opt/mnemic/plugins/
   ls /opt/mnemic/plugins/Mnemic.Enterprise.*.dll /opt/mnemic/plugins/YamlDotNet.dll
   ```

   It prints nine files:

   ```text
   /opt/mnemic/plugins/Mnemic.Enterprise.Cluster.Raft.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Cluster.Storage.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Cluster.Transport.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Cluster.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Configuration.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Licensing.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Replication.dll
   /opt/mnemic/plugins/Mnemic.Enterprise.Server.dll
   /opt/mnemic/plugins/YamlDotNet.dll
   ```

   With one of them missing, the server refuses to start and names it.

4. **On each machine**, give [the shell](../shell.md) that comes with the server the name this manual uses, `mnemic-shell`:

   ```sh
   printf '#!/bin/sh\nexec dotnet /opt/mnemic/shell/Mnemic.Shell.dll "$@"\n' \
     > /usr/local/bin/mnemic-shell
   chmod 0755 /usr/local/bin/mnemic-shell
   ```

## 2. Install the license

**On each machine**, copy your license to `/etc/mnemic/license.lic`. The same file serves all three. A license is not tied to a machine, so let only the server read it:

```sh
chown root:mnemic /etc/mnemic/license.lic
chmod 0640 /etc/mnemic/license.lic
```

## 3. Make the certificates

The servers talk to each other over TLS 1.3 and know each other by their certificates alone. You make an authority for this one cluster, and with it a certificate for each server.

1. **On one machine**, in a directory only you can enter, make the authority. Do this only once. A second time in the same directory, the commands replace the authority without asking, and every certificate made before is useless:

   ```sh
   umask 077
   openssl ecparam \
     -name prime256v1 \
     -genkey \
     -noout \
     -out cluster-ca.key
   openssl req \
     -x509 \
     -new \
     -key cluster-ca.key \
     -sha256 \
     -days 3650 \
     -subj "/CN=Mnemic cluster prod authority" \
     -addext "basicConstraints=critical,CA:TRUE" \
     -addext "keyUsage=critical,keyCertSign,cRLSign" \
     -out cluster-ca.crt
   ```

2. In the same directory, make a certificate for each server. `prod` is the name of the cluster. Choose your own if you like, and use it in step 4 as well, since it cannot change later:

   ```sh
   cluster=prod
   for node in mnemic-1 mnemic-2 mnemic-3; do
     openssl ecparam \
       -name prime256v1 \
       -genkey \
       -noout |
       openssl pkcs8 \
         -topk8 \
         -nocrypt \
         -out $node.key
     openssl req \
       -new \
       -key $node.key \
       -subj "/CN=$node" \
       -out $node.csr
     printf '%s\n' \
       "subjectAltName=DNS:$node,URI:mnemic-node://$cluster/$node" \
       "extendedKeyUsage=serverAuth,clientAuth" \
       "keyUsage=critical,digitalSignature" \
       "basicConstraints=critical,CA:FALSE" > $node.ext
     openssl x509 \
       -req \
       -in $node.csr \
       -CA cluster-ca.crt \
       -CAkey cluster-ca.key \
       -CAcreateserial \
       -sha256 \
       -days 365 \
       -extfile $node.ext \
       -out $node.crt
   done
   ```

3. Copy to each machine three files: its own certificate, its own key and `cluster-ca.crt`. **On each machine**, install them, here on `mnemic-1`:

   ```sh
   install -m 0644 \
     mnemic-1.crt /etc/mnemic/tls/node.crt
   install -m 0640 \
     -o root \
     -g mnemic \
     mnemic-1.key /etc/mnemic/tls/node.key
   install -m 0644 \
     cluster-ca.crt /etc/mnemic/tls/cluster-ca.crt
   ```

> [!WARNING]
> Keep `cluster-ca.key` offline, and on none of the three machines. Whoever has it can add a server to your cluster.

The certificates are valid for a year. A running server takes new files without a restart, so replace them before the year is over ([secure a cluster](security.md)).

### Details

With another tool, or an authority you have, a server's certificate must hold:

- the server's identity, as a URI in its subject alternative names: `mnemic-node://<cluster-id>/<node-id>`, with the two names you write in step 4;
- both extended key usages, TLS server and TLS client, since every server calls and is called;
- a key of ECDSA P-256 or P-384, or RSA of 2048 bits or more.

Use an authority that signs for this cluster and nothing else, since the servers let in whatever it signs for the cluster.

### A certificate for one server

To replace a certificate, or to add a server later, run `umask 077` and the commands of the second step again where you keep the authority, with one name alone in the line that begins the loop:

```sh
for node in mnemic-4; do
```

The other certificates stay as they are.

## 4. Write the settings

1. **On each machine**, write `/etc/mnemic/enterprise.yaml`. This is the file of `mnemic-1`:

   ```yaml title="enterprise.yaml"
   license:
     file: /etc/mnemic/license.lic

   cluster:
     enabled: true
     cluster-id: prod
     node-id: mnemic-1
     data-dir: /var/lib/mnemic/cluster
     advertise: mnemic-1:5160
     client-advertise: mnemic-1:5150
     bootstrap: true
     seeds: [mnemic-1:5160, mnemic-2:5160, mnemic-3:5160]
     tls:
       certificate-file: /etc/mnemic/tls/node.crt
       key-file: /etc/mnemic/tls/node.key
       trusted-ca-file: /etc/mnemic/tls/cluster-ca.crt
   ```

   The files of the other two differ in four lines:

   | Setting | `mnemic-1` | `mnemic-2` | `mnemic-3` |
   |---|---|---|---|
   | `node-id` | `mnemic-1` | `mnemic-2` | `mnemic-3` |
   | `advertise`, for the other servers | `mnemic-1:5160` | `mnemic-2:5160` | `mnemic-3:5160` |
   | `client-advertise`, for your applications | `mnemic-1:5150` | `mnemic-2:5150` | `mnemic-3:5150` |
   | `bootstrap` | `true` | Leave the line out | Leave the line out |

   One server forms the cluster, the one with `bootstrap: true`, and the others join it. `seeds` is the same list on all three.

2. **On each machine**, write `/etc/mnemic/server.env`, the same everywhere. It holds the server's own [variables](../configuration.md#standalone-server-environment):

   ```sh title="server.env"
   MNEMIC_ENTERPRISE_CONFIG=/etc/mnemic/enterprise.yaml
   MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
   MNEMIC_REQUIRED_PLUGINS=6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
   MNEMIC_TRUSTED_SESSION_PLUGINS=6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
   MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS=true
   MNEMIC_LOCK_FREE_READS=true
   ```

   The long id is the add-on's. [The server's own variables](settings.md#the-servers-own-variables) says what each line is for.

3. **On one machine**, in a directory only you can enter, make the password of `sa`, the user who administers the servers:

   ```sh
   (umask 077 && head -c 24 /dev/urandom | base64 > root-password)
   ```

4. Copy `root-password` to each machine, since all three take the same. **On each machine**, install it:

   ```sh
   install -m 0640 \
     -o root \
     -g mnemic \
     root-password /etc/mnemic/root-password
   ```

   Then delete the copies you installed it from, and keep the password where you keep such things.

5. To encrypt what the servers store, do it [now](#encrypt-what-the-servers-store). Later is too late.

6. **On each machine**, check the settings. This starts nothing:

   ```sh
   runuser -u mnemic \
     -- env $(cat /etc/mnemic/server.env) \
     dotnet /opt/mnemic/Mnemic.Server.dll \
     --data-dir /var/lib/mnemic/server \
     --check-config
   ```

   Its last line begins with `The configuration is valid; plugins created:` and names `Mnemic Enterprise`. Otherwise it names every setting that is wrong, and why.

### Encrypt what the servers store

A server encrypts its databases, and the cluster's log and snapshots, when it has a storage key. Its data directory is encrypted from the first start or never, so decide before step 5.

1. **On one machine**, make one key for all three:

   ```sh
   (umask 077 &&
     echo "$(cat /proc/sys/kernel/random/uuid) $(head -c 32 /dev/urandom | base64)" > storage-key)
   ```

2. Copy it to each machine. **On each machine**, install it and add its variable:

   ```sh
   install -m 0640 \
     -o root \
     -g mnemic \
     storage-key /etc/mnemic/storage-key
   echo "MNEMIC_STORAGE_KEY_FILE=/etc/mnemic/storage-key" >> /etc/mnemic/server.env
   ```

3. Put a copy of the key somewhere away from the machines, and delete the copies you installed it from.

> [!WARNING]
> Without the storage key nobody can open the databases again. A [backup of the cluster](backups.md) needs a copy of it too.

The names of your databases stay readable: the names of their files hold them, and so does the server's log.

## 5. Start the servers

1. **On each machine**, write `/etc/systemd/system/mnemic.service`. `command -v dotnet` prints the path of `dotnet`, if yours is another:

   ```ini title="mnemic.service"
   [Unit]
   Description=Mnemic server
   Wants=network-online.target
   After=network-online.target

   [Service]
   User=mnemic
   Group=mnemic
   EnvironmentFile=/etc/mnemic/server.env
   ExecStart=/usr/bin/dotnet /opt/mnemic/Mnemic.Server.dll \
       --data-dir /var/lib/mnemic/server \
       --listen-address 0.0.0.0
   Restart=on-failure
   RestartPreventExitStatus=2
   TimeoutStopSec=90
   LimitNOFILE=65536

   [Install]
   WantedBy=multi-user.target
   ```

   A server whose settings are refused ends with exit status 2, and `RestartPreventExitStatus=2` keeps systemd from starting it again and again.

2. **On each machine**, in any order, start the server:

   ```sh
   systemctl daemon-reload
   systemctl enable --now mnemic
   ```

`mnemic-1` waits until the other two answer. Then it forms the cluster and leads it. The others join, take its databases and users, and vote as soon as they have caught up, which takes seconds.

To see what a server does, read its log with `journalctl -u mnemic`. The server keeps the same log in `/var/lib/mnemic/server/logs`.

### Details

A cluster forms once. Before `mnemic-1` forms it, the server asks every address in `cluster.seeds` but its own, so that it never forms a second cluster beside one that runs:

| What it finds | What it does |
|---|---|
| A seed is silent: its name does not resolve, or nothing answers | It waits, logs `CLUSTER_BOOTSTRAP_WAITING` (1780) with the silent seeds once a minute, and asks again within 5 seconds. |
| A seed answers, but cannot reach this server at its `cluster.advertise` | It waits in the same way, and the line in the log says so. |
| Every seed answers, and none belongs to a cluster | It forms the cluster and logs `CLUSTER_BOOTSTRAPPED` (1781). |
| A seed belongs to the cluster | It refuses to start. Remove `cluster.bootstrap` and let it join. If its data was lost, give it a new `cluster.node-id` as well ([a server's two directories](directories.md)). |
| Another server has `cluster.bootstrap: true` too | Both refuse to start. Keep the setting on one. Start the others again without it first, and then the one that keeps it. |

- A server with no seed but itself forms the cluster at once, without asking.
- A seed that is never started keeps the server waiting. Start it, or take it out of `cluster.seeds`.

## 6. Check that it works

1. **On any of the machines**, ask who is in the cluster. The shell signs in as `sa` with the password from the file:

   ```sh
   export MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
   mnemic-shell -c "SHOW CLUSTER MEMBERS"
   ```

   It prints a row for each server. These columns matter now:

   | `NodeId` | `ClientAddress` | `MemberRole` | `RaftRole` |
   |---|---|---|---|
   | `mnemic-1` | `mnemic-1:5150` | `voter` | `leader` |
   | `mnemic-2` | `mnemic-2:5150` | `voter` | `follower` |
   | `mnemic-3` | `mnemic-3:5150` | `voter` | `follower` |

   One server leads, any of the three. A server that is still a `learner` is catching up. Look again a moment later.

2. **On each machine**, ask the server whether it is ready:

   ```sh
   curl -i http://127.0.0.1:5151/health/ready
   ```

   A server that does its part answers with status 200 and `{"status":"ready"}`, and any other with 503 and `{"status":"not_ready"}`. `SHOW CLUSTER HEALTH` gives [the reason](operations.md#check-that-a-server-is-ready). `/health/writable` answers 200 on the leader alone. A load balancer can ask for both, once `MNEMIC_DIAGNOSTICS_ADDRESS` in `server.env` names an address that it reaches ([run a cluster from day to day](operations.md)).

3. Lose a server on purpose, while nothing depends on it. Stop the one that leads:

   ```sh
   systemctl stop mnemic
   ```

   Another server leads within a second, and `SHOW CLUSTER MEMBERS` on one of the other machines says so. Start the stopped one again with `systemctl start mnemic`, and it follows.

### If a server does not start or join

Its log says why:

| What you see | What is wrong |
|---|---|
| The server ends with exit status 2 | A setting, the license or a file is refused. The last lines of the log name it. |
| `CLUSTER_BOOTSTRAP_WAITING` (1780) on `mnemic-1`, again and again | A server in `cluster.seeds` does not answer: it is not started, its name does not resolve, or port 5160 is closed. The line names it. |
| `TRANSPORT_PEER_REFUSED` (1602) or `TRANSPORT_OUTBOUND_REFUSED` (1603) | The servers refuse each other's certificates: one is from another authority, or a clock is wrong. Event 1603 gives the reason, so look for it in the logs of the other servers too. |
| `CLUSTER_STARTUP_REFUSED` (1761) | The settings do not fit the server's certificate, its directories or the cluster, such as another `cluster-id` than the certificate's. The line names the setting. |

[Cluster events](events.md) lists the others.

## 7. Take out the bootstrap setting

Remove the line `bootstrap: true` from the file of `mnemic-1`. No restart is needed.

The setting has done its work, and the server ignores it from now on. But a server that lost its `cluster.data-dir` must never form a second cluster, and without the line it cannot.

### Details

With `bootstrap: true` left in and no seed but its own address, a server whose `cluster.data-dir` was emptied would form a second cluster with the same name. While such a server runs in a cluster of two or more, it is degraded with `BOOTSTRAP_FLAG_UNSAFE` and logs `CLUSTER_BOOTSTRAP_FLAG_UNSAFE` (1782). Its next start is refused.

## 8. Connect your application

1. **On any of the machines**, open the shell as in step 6, with `mnemic-shell` alone, and type these statements, with a password of your own. They make a database, and an account for your application:

   ```sql
   CREATE DATABASE [shop];
   CREATE USER [app] WITH PASSWORD 'choose-a-password';
   GRANT [Writer] TO [app] ON DATABASE [shop];
   ```

   Type them there, and not after `-c`. What stands on a command line stays in your terminal's history, and every user of the machine can read it while it runs.

2. **On each machine**, print the fingerprint of the certificate that the server shows its clients. The server made that certificate itself at its first start:

   ```sh
   curl http://127.0.0.1:5151/tls
   ```

   It prints the fingerprint first:

   ```text
   {"fingerprint":"<fingerprint>","notAfter":"<instant>","port":5150}
   ```

3. Give your application one address that names all three servers and their fingerprints:

   ```text
   tcps://app:choose-a-password@mnemic-1,mnemic-2,mnemic-3/shop?fingerprint=<1>,<2>,<3>
   ```

   The address holds the password, so keep it where your application keeps its secrets.

The client finds the leader by itself, and follows it when another server takes over. [Connect an application to a cluster](connect.md) says more, also for a client that takes only one address. With [certificates of your own authority](../installation.md#use-a-certificate-of-your-own) for the clients, the address needs no fingerprints.

Before you put data into the cluster, set up its [backups](backups.md). Three copies are no backup, since a `DROP DATABASE` reaches them all.

## Start from a server that has databases

A server that holds databases can form the cluster, and the cluster then has them. Give that server `bootstrap: true`, and start the other two with no database of their own. They receive its databases and its users, including the password of `sa`.

The server logs `REPLICATION_SEED_SNAPSHOT_TAKEN` (1919) with the names of the databases before another server can join. The databases may come from an earlier cluster too: from a server that [left it](directories.md), or from the backup of a database, restored on a server outside a cluster. To bring back a cluster with its users, follow [Restore the whole cluster](backups.md#restore-the-whole-cluster).

### A server that joins loses its own databases

The databases of a server that joins are replaced by the cluster's. So a server that holds databases and does not bootstrap refuses its first start, and logs `REPLICATION_JOIN_REFUSED_LOCAL_DATABASES` (1918) with their names. Move the databases to another server, or form the cluster from this one instead.

> [!CAUTION]
> `cluster.join.discard-local-databases: true` lets the server join and drops its databases, which cannot be undone. The server logs `REPLICATION_JOIN_DISCARDS_LOCAL_DATABASES` (1950) with each name.

Remove the setting once the server has joined, so that a later start with an empty `cluster.data-dir` is refused again.

## What a start does

A server does one of three things at its start. It runs in its cluster, or it runs as a server outside a cluster, or it refuses to start. It decides by its settings, its license and what it was before. A refusal ends with exit status 2 and a sentence that says why, and changes nothing.

With no `cluster` section, or with `cluster.enabled: false`, the license does not matter:

| The server was | The start |
|---|---|
| New, or outside a cluster | It runs outside a cluster. |
| In a cluster | Refused, since it would take writes its cluster never sees. Give it back its settings, or let it [leave the cluster](directories.md#leave-a-cluster). |

With `cluster.enabled: true`:

| License | The server was | The start |
|---|---|---|
| None, without `cluster`, revoked, or ended more than 30 days ago | Anything | Refused, and it names what is wrong with the license. |
| Ended at most 30 days ago | In a cluster | It runs in its cluster, so a restart costs you nothing while you [renew](../licensing.md#restart-after-the-license-ended). |
| Ended at most 30 days ago | New, or outside a cluster | Refused. Install a renewed license first. |
| Valid, with `cluster.bootstrap: true` | New, or outside a cluster | It forms a cluster, with the databases it holds. |
| Valid | New, or outside a cluster with no databases | It joins the cluster its seeds belong to. |
| Valid | Outside a cluster, with databases | Refused, since [the cluster's databases would replace its own](#a-server-that-joins-loses-its-own-databases). |
| Valid | In a cluster | It runs in its cluster. Refused where one of its [two directories](directories.md) is missing, older than the other or another server's. |

## See also

- [Run a cluster from day to day](operations.md) — readiness, load balancers and restarts one server at a time.
- [Back up and restore a cluster](backups.md) — do this before you put data into it.
- [Monitor a cluster](monitoring.md) — what to alert on first.
- [Cluster settings](settings.md) — every setting, with its default and range.
- [Add, replace and remove servers](members.md) — grow the cluster later.
- [Upgrade a cluster](upgrades.md) — move to a new release one server at a time.
