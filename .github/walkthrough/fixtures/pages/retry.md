# A block that passes on its third attempt

The block counts its attempts in a file, which a retry leaves in place, and passes once there are three:

```bash
echo attempt >> attempts.txt
test "$(wc -l < attempts.txt)" -ge 3
echo "ready after $(wc -l < attempts.txt | tr -d ' ') attempts"
```

It prints:

```text
ready after 3 attempts
```
