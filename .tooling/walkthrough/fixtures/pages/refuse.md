# A refused line

The first block never runs, since the walk checks every block before it runs one:

```bash
echo "a block before the refused one"
```

```bash
docker run -p 5150:5150 example/server
```
