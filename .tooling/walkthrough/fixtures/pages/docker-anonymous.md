# Server container on an anonymous volume

Start a server without volumes of its own, so Docker makes an anonymous volume for each volume the image declares, such as its databases' and its backups':

```bash
docker run -d \
  --name mnemic \
  -p 127.0.0.1:5150:5150 \
  -e MNEMIC_ROOT_PASSWORD=change-this-local-password \
  ghcr.io/mnemic/mnemic:1
```

The container's volumes, one a line:

```bash
docker inspect mnemic --format '{{range .Mounts}}volume {{.Name}}{{println}}{{end}}'
```

The page leaves the container running, and the walk's cleanup removes it with its anonymous volumes.
