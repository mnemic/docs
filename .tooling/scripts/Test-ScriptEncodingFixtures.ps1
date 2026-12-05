<#
.SYNOPSIS
    Proves Test-ScriptEncoding.ps1 on repositories it writes.

.DESCRIPTION
    Writes small repositories into temporary directories, runs the encoding check over each and fails
    unless each case has its stated outcome:

    - an ASCII script, a UTF-8 script with a byte order mark and a UTF-16 one pass;
    - a script without a byte order mark that holds a non-ASCII character fails at that character's
      line, and so does a module or a data file;
    - a script under .tooling is read, and one under node_modules or another dot folder is not.

    The script writes every non-ASCII byte by its value, so it stays ASCII itself. The temporary
    directories are deleted, even after a failure.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$check = Join-Path $PSScriptRoot 'Test-ScriptEncoding.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
$roots = [System.Collections.Generic.List[string]]::new()
$ascii = [System.Text.Encoding]::ASCII

# The UTF-8 bytes of a euro sign, U+20AC.
$euro = [byte[]]@(0xE2, 0x82, 0xAC)

# Writes a repository of the given files, each a path relative to its root and the file's bytes.
function New-Repository {
    param([System.Collections.IDictionary] $Files)

    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('script-encoding-' + [System.Guid]::NewGuid().ToString('N'))
    $roots.Add($root)
    foreach($path in $Files.Keys) {
        $file = Join-Path $root $path
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $file))
        [System.IO.File]::WriteAllBytes($file, [byte[]]$Files[$path])
    }
    $root
}

function Get-Bytes {
    param([string] $Text)

    , $ascii.GetBytes($Text)
}

# Lines of ASCII text, then the bytes of one more line that holds the euro sign.
function Get-EuroScript {
    param([string] $Before)

    $bytes = [System.Collections.Generic.List[byte]]::new()
    $bytes.AddRange([byte[]](Get-Bytes $Before))
    $bytes.AddRange([byte[]](Get-Bytes "Write-Host 'price "))
    $bytes.AddRange($euro)
    $bytes.AddRange([byte[]](Get-Bytes "'`n"))
    , $bytes.ToArray()
}

function Test-Case {
    param([string] $Name, [System.Collections.IDictionary] $Files, [string[]] $Expected)

    try {
        $root = New-Repository $Files
        $actual = @(& $check -Root $root -PassThru | ForEach-Object { "$($_.Path):$($_.Line): $($_.Rule)" })
        $missing = @($Expected | Where-Object { $actual -cnotcontains $_ })
        $unexpected = @($actual | Where-Object { $Expected -cnotcontains $_ })
        if($missing.Count -gt 0 -or $unexpected.Count -gt 0) {
            $problem = "missing: $($missing -join '; ') | unexpected: $($unexpected -join '; ')"
        } else {
            $problem = $null
        }
    } catch {
        $problem = "threw: $($_.Exception.Message)"
    }
    if($problem) {
        $failures.Add("${Name}: $problem")
        Write-Host "FAIL  $Name"
        Write-Host "      $problem"
    } else {
        Write-Host "pass  $Name"
    }
}

$withBom = [System.Collections.Generic.List[byte]]::new()
$withBom.AddRange([byte[]]@(0xEF, 0xBB, 0xBF))
$withBom.AddRange([byte[]](Get-EuroScript "# A UTF-8 script with a byte order mark.`n"))
$utf16 = [System.Collections.Generic.List[byte]]::new()
$utf16.AddRange([byte[]]@(0xFF, 0xFE))
$utf16.AddRange([System.Text.Encoding]::Unicode.GetBytes("Write-Host 'price " + [string][char]0x20AC + "'`n"))

try {
    Test-Case 'an ASCII script, a UTF-8 script with a byte order mark and a UTF-16 script pass' ([ordered]@{
        'Scripts/ascii.ps1' = (Get-Bytes "Write-Host 'price EUR'`n")
        'Scripts/bom.ps1' = $withBom.ToArray()
        'Scripts/utf16.ps1' = $utf16.ToArray()
    }) @()

    Test-Case 'a script without a byte order mark fails at its first non-ASCII line' ([ordered]@{
        'Scripts/euro.ps1' = (Get-EuroScript "# One line.`n# A second line.`n")
    }) @('Scripts/euro.ps1:3: script-encoding')

    Test-Case 'a module and a data file are scripts too' ([ordered]@{
        'Scripts/Release.psm1' = (Get-EuroScript '')
        'Scripts/Release.psd1' = (Get-EuroScript "@{`n")
    }) @('Scripts/Release.psd1:2: script-encoding', 'Scripts/Release.psm1:1: script-encoding')

    Test-Case 'a script under .tooling is read, and one under node_modules or another dot folder is not' ([ordered]@{
        '.tooling/scripts/Test-Page.ps1' = (Get-EuroScript '')
        'site/node_modules/tool/install.ps1' = (Get-EuroScript '')
        '.git/hooks/pre-commit.ps1' = (Get-EuroScript '')
    }) @('.tooling/scripts/Test-Page.ps1:1: script-encoding')
} finally {
    foreach($root in $roots) {
        if(Test-Path -LiteralPath $root) {
            Remove-Item -LiteralPath $root -Recurse -Force
        }
    }
}

if($failures.Count -gt 0) {
    Write-Host ''
    $cases = if($failures.Count -eq 1) { '1 case' } else { "$($failures.Count) cases" }
    Write-Host "Script encoding fixtures: $cases failed."
    exit 1
}
Write-Host ''
Write-Host 'Script encoding fixtures passed.'
