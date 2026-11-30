# Blocks shown but not run

A block whose info string carries `no-run` is shown in the transcript and never run:

```bash no-run
echo "this block must not run"
exit 3
```

Its output is shown on the page but not compared:

```bash no-run
echo "nor must this one"
```

It prints:

```text
an output the walk never compares
```

The next block runs:

```bash
echo "the next block runs"
```

It prints:

```text
the next block runs
```
