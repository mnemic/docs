# Rows that end with a carriage return

A CSV line ends with a carriage return before its line feed, as `mnemic-shell` writes it. Git Bash drops a carriage return at the end of a command substitution, so a loop over one such row passes there with or without `tr -d '\r'`, and only a second row tells them apart.

## Two rows with their carriage returns removed

```bash
for name in $(printf 'name\r\nshop\r\ninventory\r\n' | tail -n +2 | tr -d '\r'); do
  printf '[%s]\n' "$name"
done
```

It prints:

```text
[shop]
[inventory]
```

## Two rows with their carriage returns kept

```bash
for name in $(printf 'name\r\nsales\r\narchive\r\n' | tail -n +2); do
  printf '[%s]\n' "$name"
done
```

It prints:

```text
[sales]
[archive]
```
