# Output that differs

```bash
echo "ELE-2001: Aurora headphones, 540.00"
echo "ELE-2002: Nimbus speaker, 129.00"
```

It prints:

```text
ELE-2001: Aurora headphones, 540.00
ELE-2002: Nimbus speaker, 192.00
```

The walk stops at the first failure, so the next block is not reached:

```bash
echo "a block after the failure"
```
