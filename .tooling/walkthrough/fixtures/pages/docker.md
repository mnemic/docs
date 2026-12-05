# Server container

Start a server:

```bash
docker run -d \
  --name mnemic \
  -p 127.0.0.1:5150:5150 \
  -v mnemic-data:/data \
  -e MNEMIC_ROOT_PASSWORD=change-this-local-password \
  ghcr.io/mnemic/mnemic:1
```

Its log says where it listens:

```bash
docker logs mnemic | grep 'Mnemic server listening'
```

It prints:

```text
<instant> info MnemicServer: Mnemic server listening on 0.0.0.0:5150 (TLS)
```

Remove the server and its volume:

```bash
docker rm -f mnemic
docker volume rm mnemic-data
```
