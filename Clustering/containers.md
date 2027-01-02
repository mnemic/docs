# Run a cluster in containers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Run each server of a cluster as a container, on machines of its own, on one Docker host to try it, or on Kubernetes.

The image of Mnemic Enterprise, `ghcr.io/mnemic/mnemic-enterprise`, is the [server's own image](../installation.md#server-container) with the add-on in it. This page writes `<enterprise-image>` for its name and the release you run. [Set up a cluster](setup.md) explains each file and setting that you give the containers here.

## At a glance

| What | Value |
|---|---|
| User | UID and GID `1654`. It must be able to read the license, the keys and the passwords you mount. |
| `/data` | The volume for the databases and, in `/data/cluster`, for the cluster's log |
| `/backups` | The volume for backups |
| Port 5150 | Your applications |
| Port 5160 | The other servers of the cluster, and nobody else. Nothing listens there without `cluster.enabled: true`. |
| Port 5152 | [Studio](../studio.md) |
| Port 5151 | Health and metrics, on loopback inside the container unless `MNEMIC_DIAGNOSTICS_ADDRESS` names another address |
| Health check | Every 10 seconds, whether the server is ready |
| Time to stop | Give a container 90 seconds, so that a leader hands over and closes its databases. |
| `/app/plugins` | The add-on, beside the server's own plugins |
| Release | The label `org.opencontainers.image.version` holds that of Mnemic Enterprise. |
| `/usr/share/doc/mnemic-enterprise` | The license terms, and the notices of the third-party code |

The image holds no license and no secret. You mount yours.

## Run one server on each of three machines

You need three machines with Docker that reach each other by name, and a license for three servers. This section calls them `mnemic-1`, `mnemic-2` and `mnemic-3`.

1. On each machine, make the directories `/etc/mnemic` and `/etc/mnemic/tls`. Put the same files into them as on a server without containers:

   - the license ([step 2](setup.md#2-install-the-license));
   - the certificate, its key and the authority's certificate ([step 3](setup.md#3-make-the-certificates));
   - `enterprise.yaml` and `root-password` ([step 4](setup.md#4-write-the-settings)).

   These machines have no user `mnemic`, so copy the files without giving them to one. The third step here sets who may read them.

2. In `enterprise.yaml`, set `data-dir` to a directory of the container's volume:

   ```yaml
   cluster:
     data-dir: /data/cluster
   ```

3. Let the container's user read the files, and nobody else:

   ```sh
   chown -R root:1654 /etc/mnemic
   chmod 0750 /etc/mnemic /etc/mnemic/tls
   chmod 0640 /etc/mnemic/license.lic /etc/mnemic/root-password /etc/mnemic/tls/node.key
   ```

4. On each machine, save this file as `compose.yaml`. It is the same on all three:

   ```yaml title="compose.yaml"
   services:
     mnemic:
       image: <enterprise-image>
       ports:
         - "5150:5150"
         - "5160:5160"
         - "127.0.0.1:5152:5152"
       volumes:
         - mnemic-data:/data
         - mnemic-backups:/backups
         - type: bind
           source: /etc/mnemic
           target: /etc/mnemic
           read_only: true
           bind:
             create_host_path: false
       read_only: true
       tmpfs:
         - /tmp:size=64m,mode=1777
       cap_drop:
         - ALL
       security_opt:
         - no-new-privileges:true
       environment:
         - MNEMIC_ENTERPRISE_CONFIG=/etc/mnemic/enterprise.yaml
         - MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
         - MNEMIC_REQUIRED_PLUGINS=6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
         - MNEMIC_TRUSTED_SESSION_PLUGINS=6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
         - MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS=true
         - MNEMIC_LOCK_FREE_READS=true
       restart: unless-stopped
       stop_grace_period: 90s
       mem_limit: 8g
       logging:
         driver: json-file
         options:
           max-size: "16m"
           max-file: "4"

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

5. On each machine, check the settings. This starts no server:

   ```sh
   docker compose run --rm mnemic \
     --check-config
   ```

   Its last line begins with `The configuration is valid; plugins created:` and names `Mnemic Enterprise`. Otherwise it names every setting that is wrong, and why.

6. On each machine, start the server. The first one waits for the other two, so do not wait for it:

   ```sh
   docker compose up --detach
   ```

7. Check it worked, on any of the machines:

   ```sh
   docker compose exec mnemic \
     mnemic-shell -c "SHOW CLUSTER MEMBERS"
   ```

   It prints a row for each server, with `voter` in the column `MemberRole` ([check that it works](setup.md#6-check-that-it-works)).

Then go on with [step 7 of the setup](setup.md#7-take-out-the-bootstrap-setting).

> [!IMPORTANT]
> Keep the root filesystem read-only, as this file does. In a writable one, the server's user could replace the server's own files and its plugins.

A container finds the other machines through DNS, and does not see the names in its host's `/etc/hosts`. Where the names stand only there, add them to the service with `extra_hosts`.

## Try a cluster on one Docker host

Three containers on one machine show how a cluster works. They protect you from nothing, since they fail together with the machine.

1. In an empty directory, make the certificates for `mnemic-1`, `mnemic-2` and `mnemic-3` with the commands of [step 3](setup.md#3-make-the-certificates), and `root-password` with that of [step 4](setup.md#4-write-the-settings). Copy your license there as `license.lic`.

2. On Linux, let the container's user read them. Docker Desktop on macOS and Windows does not need this step:

   ```sh
   chmod 0750 .
   chmod 0640 license.lic root-password mnemic-*.key mnemic-*.crt cluster-ca.crt
   sudo chgrp 1654 .
   sudo chown root:1654 license.lic root-password mnemic-*.key mnemic-*.crt cluster-ca.crt
   ```

   The files belong to root now, since a server refuses a key that belongs to another user than root or its own.

3. Save this file as `compose.yaml`. It gives the settings as variables, in place of a file for each server:

   ```yaml title="compose.yaml"
   x-environment: &environment
     MNEMIC_ROOT_PASSWORD_FILE: /etc/mnemic/root-password
     MNEMIC_REQUIRED_PLUGINS: 6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
     MNEMIC_TRUSTED_SESSION_PLUGINS: 6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
     MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS: "true"
     MNEMIC_LOCK_FREE_READS: "true"
     MNEMIC_ENTERPRISE__LICENSE__FILE: /etc/mnemic/license.lic
     MNEMIC_ENTERPRISE__CLUSTER__ENABLED: "true"
     MNEMIC_ENTERPRISE__CLUSTER__CLUSTER_ID: prod
     MNEMIC_ENTERPRISE__CLUSTER__DATA_DIR: /data/cluster
     MNEMIC_ENTERPRISE__CLUSTER__SEEDS: mnemic-1:5160,mnemic-2:5160,mnemic-3:5160
     MNEMIC_ENTERPRISE__CLUSTER__TLS__TRUSTED_CA_FILE: /etc/mnemic/cluster-ca.crt

   x-server: &server
     image: <enterprise-image>
     read_only: true
     tmpfs:
       - /tmp:size=64m,mode=1777
     cap_drop:
       - ALL
     security_opt:
       - no-new-privileges:true
     stop_grace_period: 90s
     mem_limit: 2g

   services:
     mnemic-1:
       <<: *server
       ports:
         - "127.0.0.1:5150:5150"
       volumes:
         - data-1:/data
         - .:/etc/mnemic:ro
       environment:
         <<: *environment
         MNEMIC_ENTERPRISE__CLUSTER__NODE_ID: mnemic-1
         MNEMIC_ENTERPRISE__CLUSTER__ADVERTISE: mnemic-1:5160
         MNEMIC_ENTERPRISE__CLUSTER__CLIENT_ADVERTISE: localhost:5150
         MNEMIC_ENTERPRISE__CLUSTER__TLS__CERTIFICATE_FILE: /etc/mnemic/mnemic-1.crt
         MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_FILE: /etc/mnemic/mnemic-1.key
         MNEMIC_ENTERPRISE__CLUSTER__BOOTSTRAP: "true"

     mnemic-2:
       <<: *server
       ports:
         - "127.0.0.1:5250:5150"
       volumes:
         - data-2:/data
         - .:/etc/mnemic:ro
       environment:
         <<: *environment
         MNEMIC_ENTERPRISE__CLUSTER__NODE_ID: mnemic-2
         MNEMIC_ENTERPRISE__CLUSTER__ADVERTISE: mnemic-2:5160
         MNEMIC_ENTERPRISE__CLUSTER__CLIENT_ADVERTISE: localhost:5250
         MNEMIC_ENTERPRISE__CLUSTER__TLS__CERTIFICATE_FILE: /etc/mnemic/mnemic-2.crt
         MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_FILE: /etc/mnemic/mnemic-2.key

     mnemic-3:
       <<: *server
       ports:
         - "127.0.0.1:5350:5150"
       volumes:
         - data-3:/data
         - .:/etc/mnemic:ro
       environment:
         <<: *environment
         MNEMIC_ENTERPRISE__CLUSTER__NODE_ID: mnemic-3
         MNEMIC_ENTERPRISE__CLUSTER__ADVERTISE: mnemic-3:5160
         MNEMIC_ENTERPRISE__CLUSTER__CLIENT_ADVERTISE: localhost:5350
         MNEMIC_ENTERPRISE__CLUSTER__TLS__CERTIFICATE_FILE: /etc/mnemic/mnemic-3.crt
         MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_FILE: /etc/mnemic/mnemic-3.key

   volumes:
     data-1:
     data-2:
     data-3:
   ```

4. Start the three servers and ask who is in the cluster:

   ```sh
   docker compose up --wait
   docker compose exec mnemic-1 \
     mnemic-shell -c "SHOW CLUSTER MEMBERS"
   ```

5. Stop the server that leads, for example with `docker compose stop mnemic-1`, and ask one of the others. Another server leads now.

An application on this machine connects to `localhost:5150`, `localhost:5250` and `localhost:5350`.

## On Kubernetes

Run the servers as a StatefulSet of three pods behind a headless Service. Each pod keeps its name and its volume, and the others find it by that name. You need three nodes that can run a pod each, a storage class with local or block storage, and `<enterprise-image>` in a registry your nodes pull from.

1. In an empty directory, make the certificates with the commands of [step 3](setup.md#3-make-the-certificates), for the names of the pods: write `mnemic-0 mnemic-1 mnemic-2` in place of `mnemic-1 mnemic-2 mnemic-3`. Make `root-password` there with the command of [step 4](setup.md#4-write-the-settings), and copy your license there as `license.lic`.

2. In the same directory, put the files into a secret:

   ```sh
   kubectl create namespace db
   kubectl create secret generic mnemic-files \
     --namespace db \
     --from-file=license.lic \
     --from-file=root-password \
     --from-file=cluster-ca.crt \
     --from-file=mnemic-0.crt \
     --from-file=mnemic-0.key \
     --from-file=mnemic-1.crt \
     --from-file=mnemic-1.key \
     --from-file=mnemic-2.crt \
     --from-file=mnemic-2.key
   ```

3. Save this file as `mnemic.yaml`. Set the image, and the memory and storage your databases need:

   ```yaml title="mnemic.yaml"
   apiVersion: v1
   kind: Service
   metadata:
     name: mnemic
     namespace: db
   spec:
     clusterIP: None
     publishNotReadyAddresses: true
     selector:
       app: mnemic
     ports:
       - name: clients
         port: 5150
       - name: servers
         port: 5160
   ---
   apiVersion: policy/v1
   kind: PodDisruptionBudget
   metadata:
     name: mnemic
     namespace: db
   spec:
     maxUnavailable: 1
     selector:
       matchLabels:
         app: mnemic
   ---
   apiVersion: apps/v1
   kind: StatefulSet
   metadata:
     name: mnemic
     namespace: db
   spec:
     serviceName: mnemic
     replicas: 3
     podManagementPolicy: Parallel
     selector:
       matchLabels:
         app: mnemic
     template:
       metadata:
         labels:
           app: mnemic
       spec:
         terminationGracePeriodSeconds: 90
         topologySpreadConstraints:
           - maxSkew: 1
             topologyKey: kubernetes.io/hostname
             whenUnsatisfiable: DoNotSchedule
             labelSelector:
               matchLabels:
                 app: mnemic
         securityContext:
           runAsNonRoot: true
           runAsUser: 1654
           runAsGroup: 1654
           fsGroup: 1654
           fsGroupChangePolicy: OnRootMismatch
         containers:
           - name: mnemic
             image: <enterprise-image>
             command: ["/bin/sh", "-c"]
             args:
               - |
                 if [ "$POD_NAME" = mnemic-0 ]; then
                   export MNEMIC_ENTERPRISE__CLUSTER__BOOTSTRAP=true
                 fi
                 exec dotnet Mnemic.Server.dll --data-dir /data --listen-address 0.0.0.0
             env:
               - name: POD_NAME
                 valueFrom:
                   fieldRef:
                     fieldPath: metadata.name
               - name: MNEMIC_ROOT_PASSWORD_FILE
                 value: /etc/mnemic/root-password
               - name: MNEMIC_REQUIRED_PLUGINS
                 value: 6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
               - name: MNEMIC_TRUSTED_SESSION_PLUGINS
                 value: 6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
               - name: MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS
                 value: "true"
               - name: MNEMIC_LOCK_FREE_READS
                 value: "true"
               - name: MNEMIC_ENTERPRISE__LICENSE__FILE
                 value: /etc/mnemic/license.lic
               - name: MNEMIC_ENTERPRISE__CLUSTER__ENABLED
                 value: "true"
               - name: MNEMIC_ENTERPRISE__CLUSTER__CLUSTER_ID
                 value: prod
               - name: MNEMIC_ENTERPRISE__CLUSTER__NODE_ID
                 value: $(POD_NAME)
               - name: MNEMIC_ENTERPRISE__CLUSTER__DATA_DIR
                 value: /data/cluster
               - name: MNEMIC_ENTERPRISE__CLUSTER__ADVERTISE
                 value: $(POD_NAME).mnemic.db.svc:5160
               - name: MNEMIC_ENTERPRISE__CLUSTER__CLIENT_ADVERTISE
                 value: $(POD_NAME).mnemic.db.svc:5150
               - name: MNEMIC_ENTERPRISE__CLUSTER__SEEDS
                 value: "mnemic-0.mnemic.db.svc:5160,\
                   mnemic-1.mnemic.db.svc:5160,\
                   mnemic-2.mnemic.db.svc:5160"
               - name: MNEMIC_ENTERPRISE__CLUSTER__TLS__CERTIFICATE_FILE
                 value: /etc/mnemic/$(POD_NAME).crt
               - name: MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_FILE
                 value: /etc/mnemic/$(POD_NAME).key
               - name: MNEMIC_ENTERPRISE__CLUSTER__TLS__TRUSTED_CA_FILE
                 value: /etc/mnemic/cluster-ca.crt
             ports:
               - containerPort: 5150
               - containerPort: 5160
             readinessProbe:
               exec:
                 command: ["dotnet", "/app/Mnemic.Server.dll", "--check-ready"]
               periodSeconds: 10
               timeoutSeconds: 3
               failureThreshold: 3
             resources:
               requests:
                 memory: 1Gi
               limits:
                 memory: 8Gi
             securityContext:
               readOnlyRootFilesystem: true
               allowPrivilegeEscalation: false
               capabilities:
                 drop: [ALL]
             volumeMounts:
               - name: data
                 mountPath: /data
               - name: files
                 mountPath: /etc/mnemic
                 readOnly: true
               - name: tmp
                 mountPath: /tmp
         volumes:
           - name: files
             secret:
               secretName: mnemic-files
               defaultMode: 0440
           - name: tmp
             emptyDir:
               medium: Memory
               sizeLimit: 64Mi
     volumeClaimTemplates:
       - metadata:
           name: data
         spec:
           accessModes: [ReadWriteOnce]
           resources:
             requests:
               storage: 20Gi
   ```

4. Start the three servers, and wait until they are ready:

   ```sh
   kubectl apply --filename mnemic.yaml
   kubectl rollout status statefulset/mnemic \
     --namespace db
   ```

5. Ask who is in the cluster. It prints a row for each pod, with `voter` in the column `MemberRole`:

   ```sh
   kubectl exec mnemic-0 \
     --namespace db \
     -- mnemic-shell -c "SHOW CLUSTER MEMBERS"
   ```

6. Take the two keys `command` and `args` out of `mnemic.yaml`, and apply it again. They were there for `cluster.bootstrap`, which has done [its work](setup.md#7-take-out-the-bootstrap-setting). Kubernetes replaces the pods one after another, and the cluster goes on.

Applications in the same Kubernetes connect to `mnemic-0.mnemic.db.svc`, `mnemic-1.mnemic.db.svc` and `mnemic-2.mnemic.db.svc`, all three in one [connection URL](connect.md#connect).

### Details

| Part | Why |
|---|---|
| `clusterIP: None` | Each pod has a name of its own, such as `mnemic-0.mnemic.db.svc`. `cluster.seeds` and `cluster.advertise` hold these names, never the name of the Service. |
| `publishNotReadyAddresses` | The name of a pod resolves before the pod is ready. The servers need it to form the cluster. |
| `podManagementPolicy: Parallel` | The pods start together. In order, the first would wait for pods that Kubernetes has not started. |
| `command` and `args` | Only `mnemic-0` gets `cluster.bootstrap: true`. Two servers with it refuse to start. |
| `defaultMode: 0440` and `fsGroup` | The server's user reads the secret, and nobody else. With the usual mode `0644` the server [refuses its key](security.md#set-the-files-modes). |
| `/data/cluster` | A directory inside the volume, never its mount point |
| `topologySpreadConstraints` | The pods run on different nodes, so that a lost node takes one server. |
| `PodDisruptionBudget` | Draining nodes stops one server at a time. |
| `terminationGracePeriodSeconds: 90` | A leader hands over before it stops. |
| Readiness probe | A server that waits for the others is not ready ([readiness on Kubernetes](../operations.md#run-the-server-on-kubernetes)). |
| No liveness probe | A probe on readiness would restart the first pod again and again while it waits for the others. If you want one, use `/health/live`. |

## Turn a single server into one with the add-on

The image runs without a cluster too. Put `<enterprise-image>` in place of `ghcr.io/mnemic/mnemic:1` in the compose file of [installation](../installation.md#run-the-server), and leave the rest as it is. With no setting of the add-on, the server behaves as before, and its log says `ENTERPRISE_INACTIVE` (1503).

To go back, name the server's own image again, in the same release, and remove `MNEMIC_REQUIRED_PLUGINS` if you set it. With the variable, a server without the add-on refuses to start. That is what the variable is for, so set it on every server of a cluster. The image sets it as well.

## Build an image of your own

If you received the add-on as files, add them to the server's image. Take the release that `doc/addon.json` names under `server`:

```dockerfile title="Dockerfile"
FROM ghcr.io/mnemic/mnemic:<version>
COPY --chown=0:0 plugins/ /app/plugins/
COPY --chown=0:0 doc/ /usr/share/doc/mnemic-enterprise/
ENV MNEMIC_REQUIRED_PLUGINS=6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
EXPOSE 5160
```

Build it in the folder you received with Mnemic Enterprise, which holds `plugins` and `doc`:

```sh
docker build \
  --file Dockerfile \
  --tag mnemic-enterprise \
  .
```

## If a container does not start

`docker compose logs` shows why. The server lists every problem with its settings at once, and ends with exit status 2:

```text
Invalid server configuration: The Enterprise configuration has 9 errors:
  - license.file: not set, but required because cluster.enabled is true
    (environment variable MNEMIC_ENTERPRISE__CLUSTER__ENABLED)
  - cluster.cluster-id: not set, but required because cluster.enabled is true
    (environment variable MNEMIC_ENTERPRISE__CLUSTER__ENABLED)
...
```

- **The license is not valid, though you mounted it.** Docker's short form, `-v /etc/mnemic/license.lic:…`, makes an empty directory where the file is missing on the host. Use a mount of `type: bind` with `create_host_path: false`, or `--mount type=bind`, which refuse to start the container instead.
- **A file cannot be read.** It must be readable by UID `1654`.
- **The first server waits, and its log repeats `CLUSTER_BOOTSTRAP_WAITING` (1780).** The line names the server that does not answer. [If a server does not start or join](setup.md#if-a-server-does-not-start-or-join) lists the reasons.

## See also

- [Set up a cluster](setup.md) — what each file and setting is for.
- [Cluster settings](settings.md) — every setting and its variable.
- [Run a cluster from day to day](operations.md) — readiness, load balancers and restarts one server at a time.
- [Upgrade a cluster](upgrades.md) — move the containers to a new release one at a time.
- [Installation](../installation.md#server-container) — the server's own image, its tags and what it holds.
