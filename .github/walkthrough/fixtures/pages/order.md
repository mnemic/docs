# Block order

Blocks run in page order, and each one adds its name to the same file.

```bash
echo one >> order.txt
```

```bash
echo two >> order.txt
```

The third block adds its name and prints the file:

```bash
echo three >> order.txt
cat order.txt
```

It prints:

```text
one
two
three
```
