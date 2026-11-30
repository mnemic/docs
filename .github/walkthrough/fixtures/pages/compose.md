# Server in a compose project

Write the compose file:

```yaml title="compose.yaml"
services:
  mnemic:
    image: ghcr.io/mnemic/mnemic:1
    ports:
      - "5150:5150"
    volumes:
      - mnemic-data:/data
    environment:
      - MNEMIC_ROOT_PASSWORD=change-this-local-password

volumes:
  mnemic-data:
```

Start the server:

```bash
docker compose up -d
```

Its log says where it listens:

```bash
docker compose logs --no-log-prefix mnemic | grep 'Mnemic server listening'
```

It prints:

```text
<instant> info MnemicServer: Mnemic server listening on 0.0.0.0:5150 (TLS)
```

Stop the server and delete its volume:

```bash
docker compose down --volumes
```
