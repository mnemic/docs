# Twins

A bash block and its PowerShell twin, then a bash block of its own, whose output only the bash walk compares:

```bash
export WALK_TWIN=1
```

```powershell
$env:WALK_TWIN = '1'
```

```bash
echo "bash alone sees $WALK_TWIN"
```

It prints:

```text
bash alone sees 1
```

A twin pair, then a PowerShell block of its own, whose output only the PowerShell walk compares:

```bash
echo "the twin in bash"
```

```powershell
"the twin in PowerShell"
```

```powershell
"PowerShell alone sees $env:WALK_TWIN"
```

It prints:

```text
PowerShell alone sees 1
```
