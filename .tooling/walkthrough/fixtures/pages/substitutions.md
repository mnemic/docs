# Substitutions

```bash
echo "docker run --name mnemic ghcr.io/mnemic/mnemic:1"
```

It prints:

```text
docker run --name mnemic ghcr.io/mnemic/mnemic:1
```

```bash
echo "docker pull ghcr.io/mnemic/mnemic:1"
```

A find matches only where no letter, digit, `_`, `.` or `-` adjoins it, so these names stay as they are:

```bash
echo "docker run --name mnemic-replica -v my-mnemic-data:/d -v mnemic-data-backup:/b ghcr.io/mnemic/mnemic:10"
```

It prints:

```text
docker run --name mnemic-replica -v my-mnemic-data:/d -v mnemic-data-backup:/b ghcr.io/mnemic/mnemic:10
```
