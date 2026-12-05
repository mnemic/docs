# A block that runs too long

The walk stops a block that runs longer than its timeout, with every process the block started:

```bash
bash -c 'sleep 6; echo "too late" > "$WALK_MARKER.timeout"' &
echo "waiting"
sleep 30
echo "the timeout stops the block before this line"
```
