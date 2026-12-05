# Output that matches

`<uuid>`, `<instant>` and `<n>` stand for values that vary inside a line, a line of `...` stands for any number of lines, and trailing white space is ignored:

```bash
printf 'order %s\n' 6f1c2a9e-4b7d-4c1e-9a3f-2b8d7e6c5a41
printf 'placed %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf 'lines %s   \n' "$RANDOM"
printf 'first\nsecond\nthird\nlast\n'
```

It prints:

```text
order <uuid>
placed <instant>
lines <n>
first
...
last
```

A line of `...` also matches no line at all:

```bash
echo alone
```

It prints:

```text
...
alone
...
```
