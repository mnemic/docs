# Lines the compose profile refuses

The compose file names objects outside the compose project, an image the walk does not test and a host port it does not map:

```yaml title="compose.yaml"
name: shop
services:
  mnemic:
    image: ghcr.io/mnemic/mnemic:1
    container_name: shop-server
    ports:
      - "5150:5150"
      - "5152:5152"
      - "127.0.0.1:5152:5152"
      - 5152:5152
    volumes:
      - mnemic-data:/data
      - shared:/shared
    networks:
      - outside
  older:
    image: ghcr.io/mnemic/mnemic
networks:
  outside:
    external: true
volumes:
  mnemic-data:
  shared:
    name: shared-data
```

Every line of this block leaves the compose project, names a project of its own or reaches a host port the walk does not map:

```bash
docker compose -p shop up -d
docker compose --file compose.yaml --project-name=shop up -d
export COMPOSE_PROJECT_NAME=shop
docker volume rm mnemic-data
docker exec mnemic-mnemic-1 mnemic-shell
docker run --rm ghcr.io/mnemic/mnemic:1 --version
docker system prune --volumes
curl --insecure https://[::1]:5152/
```

The compose project keeps every line of this block to the walk's own objects:

```bash
docker compose up -d
docker compose logs --no-log-prefix mnemic
docker compose exec -T mnemic mnemic-shell --version
docker compose exec mnemic mkdir -p /backups/pre-upgrade
docker compose down --volumes
docker volume ls
curl --insecure https://localhost:5152/
curl --insecure https://127.0.0.1:5152/
```
