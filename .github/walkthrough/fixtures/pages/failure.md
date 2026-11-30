# A block that fails

A command that fails stops the block, and the walk names the page line it is on:

```bash
echo "before the failure"
ls no-such-file
echo "after the failure"
```
