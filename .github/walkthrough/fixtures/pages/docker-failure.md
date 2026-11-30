# Server container after a failure

Start a server:

```bash
docker run -d \
  --name mnemic \
  -p 127.0.0.1:5150:5150 \
  -v mnemic-data:/data \
  -e MNEMIC_ROOT_PASSWORD=change-this-local-password \
  ghcr.io/mnemic/mnemic:1
```

A command that fails stops the walk before the page removes the server, and the walk's cleanup removes the container and its volume:

```bash
docker exec mnemic false
```

```bash
docker rm -f mnemic
docker volume rm mnemic-data
```
