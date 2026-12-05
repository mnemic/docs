# Titled files

A titled block is written as a file, in the folders its title names:

```yaml title="config/app.yaml"
name: walkthrough
image: ghcr.io/mnemic/mnemic:1
```

A titled shell block is written too, and runs only when another block runs it:

```bash title="greet.sh"
echo "hello from greet.sh"
```

```bash
cat config/app.yaml
bash greet.sh
```

It prints:

```text
name: walkthrough
image: ghcr.io/mnemic/mnemic:1
hello from greet.sh
```
