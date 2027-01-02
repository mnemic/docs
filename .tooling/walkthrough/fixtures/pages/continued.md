# A failing command over several lines

The walk names the line a failing command starts on:

```bash
echo "before the failure"
bash \
  --noprofile \
  --norc \
  -c 'exit 2'
echo "after the failure"
```
