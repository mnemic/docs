# A process left in the background

A process a block starts in the background ends with the block, and the transcript names it:

```bash
bash -c 'sleep 4; echo "too late" > "$WALK_MARKER.background"' &
echo "started"
```

It prints:

```text
started
```

The next block runs at once:

```bash
echo "the next block"
```
