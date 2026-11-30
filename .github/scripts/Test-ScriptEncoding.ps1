<#
.SYNOPSIS
    Fails unless every PowerShell file of the repository reads the same in Windows PowerShell 5.1 as in
    PowerShell 7.

.DESCRIPTION
    Windows PowerShell 5.1 reads a script file that has no byte order mark in the system's ANSI code page,
    while PowerShell 7 reads it as UTF-8. A non-ASCII character in such a file, such as a euro sign the
    walkthrough compares or a dash in a message, then becomes other characters in 5.1, and the script
    checks or prints something else there without failing. So every .ps1, .psm1 and .psd1 file under
    -Root is either ASCII, or starts with a byte order mark (UTF-8, or UTF-16 in either byte order).

    Prints each file that is neither as path:line: script-encoding: message, at the first line that holds
    a non-ASCII byte, and exits with 1; exits with 0 when every file passes. A path with a part that
    starts with a dot, other than .github, or a node_modules folder is not read.
    Test-ScriptEncodingFixtures.ps1 proves the check.

.PARAMETER Root
    The repository's root. By default the directory that holds the .github folder this script is in.

.PARAMETER PassThru
    Returns the failures as objects, and neither prints nor exits.

.PARAMETER GitHubAnnotations
    Also prints each failure as a GitHub Actions error annotation.

.EXAMPLE
    pwsh .github/scripts/Test-ScriptEncoding.ps1
#>
[CmdletBinding()]
param(
    [string] $Root,
    [switch] $PassThru,
    [switch] $GitHubAnnotations
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
$Root = [System.IO.Path]::GetFullPath($PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root)).TrimEnd('\', '/')
if(-not [System.IO.Directory]::Exists($Root)) {
    throw "The repository's root '$Root' does not exist."
}

$extensions = @('.ps1', '.psm1', '.psd1')

function Get-ScriptPath {
    param([string] $Directory, [string] $Prefix)

    $files = [System.IO.Directory]::GetFiles($Directory)
    [System.Array]::Sort($files, [System.StringComparer]::Ordinal)
    foreach($file in $files) {
        $name = [System.IO.Path]::GetFileName($file)
        if($extensions -contains [System.IO.Path]::GetExtension($name).ToLowerInvariant()) {
            $Prefix + $name
        }
    }
    $directories = [System.IO.Directory]::GetDirectories($Directory)
    [System.Array]::Sort($directories, [System.StringComparer]::Ordinal)
    foreach($subdirectory in $directories) {
        $name = [System.IO.Path]::GetFileName($subdirectory)
        if(($name -ceq '.github' -or -not $name.StartsWith('.')) -and $name -cne 'node_modules') {
            Get-ScriptPath $subdirectory ($Prefix + $name + '/')
        }
    }
}

# Whether the bytes open with a byte order mark: UTF-8, UTF-16 little-endian or UTF-16 big-endian.
function Test-ByteOrderMark {
    param([byte[]] $Bytes)

    ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) -or
        ($Bytes.Length -ge 2 -and (($Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) -or ($Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF)))
}

$failures = [System.Collections.Generic.List[object]]::new()
foreach($path in (Get-ScriptPath $Root '')) {
    $bytes = [System.IO.File]::ReadAllBytes([System.IO.Path]::Combine($Root, $path.Replace('/', [System.IO.Path]::DirectorySeparatorChar)))
    if(Test-ByteOrderMark $bytes) {
        continue
    }
    $line = 1
    for($index = 0; $index -lt $bytes.Length; $index++) {
        if($bytes[$index] -eq 0x0A) {
            $line++
        } elseif($bytes[$index] -gt 0x7F) {
            $message = 'a non-ASCII character in a file without a byte order mark, which Windows PowerShell 5.1 reads in the ANSI code page: write the line in ASCII, spelling a character by its code point such as [char]0x20AC, or save the file as UTF-8 with a byte order mark.'
            $failures.Add([pscustomobject]@{ Path = $path; Line = $line; Rule = 'script-encoding'; Message = $message; Text = "$($path):$($line): script-encoding: $message" })
            break
        }
    }
}

if($PassThru) {
    return $failures.ToArray()
}
foreach($failure in $failures) {
    Write-Host $failure.Text
    if($GitHubAnnotations) {
        Write-Host "::error file=$($failure.Path),line=$($failure.Line),title=script-encoding::$($failure.Message)"
    }
}
if($failures.Count -gt 0) {
    $files = if($failures.Count -eq 1) { '1 file' } else { "$($failures.Count) files" }
    Write-Host "Script encoding failed: $files."
    exit 1
}
Write-Host 'Script encoding passed.'
