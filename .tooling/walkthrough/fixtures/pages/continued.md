# A failing command over several lines

The walk names the line a failing command starts on:

```bash
echo "before the failure"
ls \
  -l \
  --color=never \
  no-such-file
echo "after the failure"
```
