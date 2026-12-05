# Placeholders

Each section holds cases of the output grammar in `.tooling/STYLE.md`. The first section's output matches by every form the grammar names. Each later section, walked alone, fails at the one line the grammar refuses.

## Every form

```bash
cat <<'EOF'
uuid: 6f1c2a9e-4b7d-4c1e-9a3f-2b8d7e6c5a41
upper-case uuid: 6F1C2A9E-4B7D-4C1E-9A3F-2B8D7E6C5A41
minutes: 2026-11-26 17:25
seconds: 2026-11-26T17:25:41
zulu: 2026-11-26T17:25:41Z
fraction: 2026-11-26T17:25:41.412Z
comma fraction: 2026-11-26 17:25:41,412
offset: 2026-11-26 17:25:41+01:00
offset without a colon: 2026-11-26T17:25:41-0130
hours offset: 2026-11-26T17:25:41+01
python: 2026-11-26 17:25:41.412000+00:00
utc: 2026-11-26 17:25:41 UTC
offset after a space: 2026-11-26 17:25:41 +01:00
go: 2026-11-26 17:25:41.412 +0000 UTC
zone id: 2026-11-26T17:25:41.412+01:00[Europe/Stockholm]
utc zone id: 2026-11-26T17:25:41Z[UTC]
inside a line: placed 2026-11-26T17:25:41Z by app
number: 42
negative: -7
decimal: 540.00
hex: 3f9a0c7b
upper-case hex: 3F9A0C7B
fingerprint: 61D200C7AF38A617052321C7A705C9907EB24E4DBEE4B45EA8EE87643A4941BF
lower-case fingerprint: 61d200c7af38a617052321c7a705c9907eb24e4dbee4b45ea8ee87643a4941bf
fingerprint inside a URL: tcps://localhost:5150/shop?fingerprint=61D200C7AF38A617052321C7A705C9907EB24E4DBEE4B45EA8EE87643A4941BF
EOF
printf 'spaces and tabs at the end \t \n'
```

It prints:

```text
uuid: <uuid>
upper-case uuid: <uuid>
minutes: <instant>
seconds: <instant>
zulu: <instant>
fraction: <instant>
comma fraction: <instant>
offset: <instant>
offset without a colon: <instant>
hours offset: <instant>
python: <instant>
utc: <instant>
offset after a space: <instant>
go: <instant>
zone id: <instant>
utc zone id: <instant>
inside a line: placed <instant> by app
number: <n>
negative: <n>
decimal: <n>
hex: <hex>
upper-case hex: <hex>
fingerprint: <fingerprint>
lower-case fingerprint: <fingerprint>
fingerprint inside a URL: tcps://localhost:5150/shop?fingerprint=<fingerprint>
spaces and tabs at the end
```

## A digit outside ASCII in an instant

```bash
echo 'arabic-indic instant: ٢٠٢٦-١١-٢٦T١٧:٢٥:٤١Z'
```

It prints:

```text
arabic-indic instant: <instant>
```

## A digit outside ASCII in a number

```bash
echo 'arabic-indic number: ٤٢'
```

It prints:

```text
arabic-indic number: <n>
```

## A fingerprint one digit short

```bash
echo 'short fingerprint: 61D200C7AF38A617052321C7A705C9907EB24E4DBEE4B45EA8EE87643A4941B'
```

It prints:

```text
short fingerprint: <fingerprint>
```

## A fingerprint one digit long

```bash
echo 'long fingerprint: 61D200C7AF38A617052321C7A705C9907EB24E4DBEE4B45EA8EE87643A4941BF0'
```

It prints:

```text
long fingerprint: <fingerprint>
```

## A letter past f in hexadecimal digits

```bash
echo 'hex: 3f9g'
```

It prints:

```text
hex: <hex>
```

## A digit outside ASCII in hexadecimal digits

```bash
echo 'arabic-indic hex: ٣f'
```

It prints:

```text
arabic-indic hex: <hex>
```

## A zone by another name

```bash
echo 'central european: 2026-11-26 17:25:41 CET'
```

It prints:

```text
central european: <instant>
```

## An indented line of dots

```bash
printf 'first\nsecond\nlast\n'
```

It prints:

```text
first
  ...
last
```

## A carriage return inside a line

```bash
printf 'carriage before\rcarriage after\n'
```

It prints:

```text
carriage before
carriage after
```

## Other white space at the end of a line

```bash
printf 'form feed at the end\f\n'
```

It prints:

```text
form feed at the end
```

## A vertical tab at the end of a line

```bash
printf 'vertical tab at the end\v\n'
```

It prints:

```text
vertical tab at the end
```

## A NUL at the end of a line

```bash
printf 'nul at the end\0\n'
```

It prints:

```text
nul at the end
```
