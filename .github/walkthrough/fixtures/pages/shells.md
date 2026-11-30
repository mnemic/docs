# Shells

Each shell's blocks run and the other shell's blocks are left alone. The folder, the environment, the variables and the functions one block leaves carry over to the next:

```bash
mkdir -p shop
cd shop
export WALK_GREETING=hello
count=3
```

```powershell
New-Item -ItemType Directory -Path shop -Force | Out-Null
Set-Location shop
$env:WALK_GREETING = 'hello'
$count = 3
```

```bash
echo "$WALK_GREETING from $(basename "$PWD"), count $count"
```

```powershell
"$env:WALK_GREETING from $(Split-Path -Leaf (Get-Location)), count $count"
```

It prints:

```text
hello from shop, count 3
```

A function one block defines runs in the next, and text outside ASCII arrives intact:

```bash
greet() {
    echo "greetings, $1: prices in €"
}
```

```powershell
function Get-Greeting($Name) {
    "greetings, ${Name}: prices in €"
}
```

```bash
greet reader
```

```powershell
Get-Greeting reader
```

It prints:

```text
greetings, reader: prices in €
```

An array one block makes is still an array in the next:

```bash
items=(first second)
```

```powershell
$items = @('first', 'second')
```

```bash
echo "${#items[@]} items, the last ${items[1]}"
```

```powershell
"$($items.Length) items, the last $($items[1])"
```

It prints:

```text
2 items, the last second
```

The profile's environment reaches every block, and a variable one block removes stays removed in the next:

```bash
echo "from the profile: [${WALK_FROM_PROFILE:-}]"
unset WALK_FROM_PROFILE
```

```powershell
"from the profile: [$env:WALK_FROM_PROFILE]"
Remove-Item -Path Env:WALK_FROM_PROFILE
```

It prints:

```text
from the profile: [set by the profile]
```

```bash
echo "from the profile: [${WALK_FROM_PROFILE:-}]"
```

```powershell
"from the profile: [$env:WALK_FROM_PROFILE]"
```

It prints:

```text
from the profile: []
```
