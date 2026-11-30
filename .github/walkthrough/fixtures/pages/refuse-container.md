# Lines the container profile refuses

Every line of this block works on a Docker object the walk does not own, or on an image it does not test, so the walk stops before its first block:

```bash
docker run -d --name mnemic-replica ghcr.io/mnemic/mnemic:1
docker run -d ghcr.io/mnemic/mnemic:1
docker create ghcr.io/mnemic/mnemic:1
docker run -d --name mnemic -v mnemic-data-backup:/backup ghcr.io/mnemic/mnemic:1
docker run -d --name mnemic --mount source=other-data,target=/data ghcr.io/mnemic/mnemic:1
docker volume rm mnemic-data-backup
docker volume create other-data
docker rm -f mnemic-replica
docker rm -f "$(docker ps -aq)"
docker stop -t 5 mnemic-replica
docker exec -e LEVEL=debug mnemic-replica mnemic-shell
docker logs --tail 5 mnemic-replica
docker inspect --format '{{.State.Status}}' mnemic-replica
docker cp mnemic-replica:/data ./backup
docker port mnemic-replica
docker network create shop
docker volume prune --force
docker system prune
docker pull ghcr.io/mnemic/mnemic
docker pull ghcr.io/mnemic/mnemic:latest
docker pull ghcr.io/mnemic/mnemic:10
docker run -d --name mnemic -p 0.0.0.0:5150:5150 ghcr.io/mnemic/mnemic:1
docker run -d --name mnemic -p 0.0.0.0:5152:5152 ghcr.io/mnemic/mnemic:1
curl --insecure https://[::1]:5152/
docker run --detach \
  -v mnemic-data:/data \
  ghcr.io/mnemic/mnemic:1
```

A PowerShell command continued by backticks is read as one line, as a bash one continued by backslashes is:

```powershell
docker run --detach `
  -v mnemic-data:/data `
  ghcr.io/mnemic/mnemic:1
```

The profile maps every line of this block onto the walk's own objects, so it refuses none of them:

```bash
docker run -d --name mnemic -p 127.0.0.1:5150:5150 -v mnemic-data:/data -e MNEMIC_ROOT_PASSWORD=change-this-local-password ghcr.io/mnemic/mnemic:1
docker run -d \
  --name mnemic \
  -p 5150:5150 \
  -p 5152:5152 \
  -v mnemic-data:/data \
  ghcr.io/mnemic/mnemic:1
docker run -d --name mnemic -p 127.0.0.1:5152:5152 -v mnemic-data:/data ghcr.io/mnemic/mnemic:1
docker run -d --name mnemic --publish 5152:5152 ghcr.io/mnemic/mnemic:1
curl --insecure https://localhost:5152/
curl --insecure https://127.0.0.1:5152/
docker run --rm ghcr.io/mnemic/mnemic:1 --version
docker run --rm -v "$PWD/backup:/backup" -v mnemic-data:/data ghcr.io/mnemic/mnemic:1 --version
docker exec -it mnemic mnemic-shell --database shop
docker logs mnemic | grep 'listening'
docker rm -f mnemic && docker volume rm mnemic-data
docker stop mnemic
docker cp mnemic:/data/backup ./backup
docker inspect mnemic --format '{{range .Mounts}}{{.Name}} {{end}}'
composer init --no-interaction --name example/shop
curl -v https://example.com:443/
docker volume ls
export MNEMIC_URL='tcps://sa:change-this-local-password@localhost:5150/shop'
docker rm -f --volumes mnemic
```

The profile maps a PowerShell command continued by backticks as it maps one line:

```powershell
docker run -d `
  --name mnemic `
  -p 127.0.0.1:5150:5150 `
  -v mnemic-data:/data `
  ghcr.io/mnemic/mnemic:1
```
