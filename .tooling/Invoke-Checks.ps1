<#
.SYNOPSIS
    Runs every check the manual holds itself to, and exits with 1 when one fails.

.DESCRIPTION
    A check is a script named Test-*.ps1 anywhere under .tooling: the style lint over the manual and its fixture
    test, the script encoding check and its fixture test, and the walkthrough's fixture test. Each runs without
    arguments, in a PowerShell of its own of the kind this script runs in, from the manual's root, and prints what it
    prints; then this script lists each check with its exit code. A new check runs by being named Test-*.ps1, so none
    is left out by a list to keep. Every check runs, whatever the ones before it did.

    The walkthrough's fixture test runs its cases that need no Docker; its Docker cases run where a walk names a
    server image with -Image (walkthrough/README.md). Nothing runs on GitHub: the maintainer runs this script before a
    change lands on main, and the Mnemic repository's qualification runs it on the manual it pins.

.EXAMPLE
    pwsh .tooling/Invoke-Checks.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .tooling/Invoke-Checks.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$shell = (Get-Process -Id $PID).Path
$arguments = @('-NoProfile')
if([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) {
    $arguments += @('-ExecutionPolicy', 'Bypass')
}

$checks = @(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -Filter 'Test-*.ps1' |
    ForEach-Object { $_.FullName.Substring($root.Length + 1).Replace('\', '/') } |
    Sort-Object -CaseSensitive)
if($checks.Length -eq 0) {
    Write-Host "No Test-*.ps1 script is under $PSScriptRoot."
    exit 1
}

$results = New-Object System.Collections.Generic.List[object]
Push-Location -LiteralPath $root
try {
    foreach($check in $checks) {
        Write-Host ''
        Write-Host "== $check"
        $global:LASTEXITCODE = 0
        & $shell @arguments -File (Join-Path $root $check)
        $results.Add([pscustomobject]@{ Check = $check; ExitCode = $LASTEXITCODE })
    }
} finally {
    Pop-Location
}

Write-Host ''
$failed = 0
foreach($result in $results) {
    if($result.ExitCode -eq 0) {
        Write-Host "PASS  $($result.Check)"
    } else {
        $failed++
        Write-Host "FAIL  $($result.Check) (exit $($result.ExitCode))"
    }
}
if($failed -gt 0) {
    Write-Host "$failed of $($results.Count) checks failed."
    exit 1
}
Write-Host "Every check passed: $($results.Count) scripts."
exit 0
