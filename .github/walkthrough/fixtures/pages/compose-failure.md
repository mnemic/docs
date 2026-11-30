# Compose project after a failure

Write the compose file, with a second volume that the profile's cleanup does not name:

```yaml title="compose.yaml"
services:
  mnemic:
    image: ghcr.io/mnemic/mnemic:1
    ports:
      - "5150:5150"
    volumes:
      - mnemic-data:/data
      - scratch:/scratch
    environment:
      - MNEMIC_ROOT_PASSWORD=change-this-local-password

volumes:
  mnemic-data:
  scratch:
```

Start the server:

```bash
docker compose up -d
```

A command that fails stops the walk before the page stops the project, and the walk's cleanup removes everything the project made:

```bash
docker compose exec -T mnemic false
```

```bash
docker compose down --volumes
```
