<#
.SYNOPSIS
Fails unless a workflow step runs every test script under .github/ on every pull request.

.DESCRIPTION
A test script is a file named Test-*.ps1 anywhere under .github/: the style lint and its fixture test, the
walkthrough's fixture test, and this check and its fixture test. A step of a workflow in .github/workflows/ proves that
every pull request runs one when all of these hold, and no other step counts:

- The workflow runs on pull_request with no filter: on: pull_request, a list that holds it, or a pull_request: key
  without a value.
- Neither the step nor its job has an if: other than success(), !cancelled() or always(), bare or inside ${{ }}, so the
  step runs whenever the steps before it pass. Neither has a continue-on-error: other than false, so the script's
  failure fails the workflow.
- Its run:, inline, quoted or a literal block (|), holds one command besides blank lines and # comments. That command
  is the script's path from the repository's root, with or without a leading ./, then its arguments, without ; & | < >,
  a backtick or a #.

The check reads the block-style YAML that workflows are written in: mappings, sequences, plain and quoted values on
one line, one-line lists and literal or folded blocks. A workflow that uses anything else, such as an anchor, an alias,
a tag, a flow mapping or a value over several lines, proves nothing, and the check says where it stopped reading.

Prints each script no step proves as path:1: workflow-coverage: message, after each step that names the script but
proves nothing, with the reason. With -GitHubAnnotations it prints them as GitHub Actions annotations. Exits with 1
when a script goes unrun, and with 0 otherwise. Test-WorkflowCoverageFixtures.ps1 proves the check.

.EXAMPLE
pwsh .github/scripts/Test-WorkflowCoverage.ps1
#>
[CmdletBinding()]
param(
    [string] $Root,

    [switch] $GitHubAnnotations
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if([string]::IsNullOrEmpty($Root)) {
    $Root = Join-Path $PSScriptRoot '../..'
} else {
    $Root = $PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root)
}
$Root = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
$github = Join-Path $Root '.github'
$workflows = Join-Path $github 'workflows'
$utf8 = New-Object System.Text.UTF8Encoding($false, $true)
$keyPattern = '^(?<key>[A-Za-z0-9_][^\s:#]*|"[^"]*"|''[^'']*'')[ ]*:(?:[ ]+(?<rest>.*))?$'

# The workflow the reader is in: its lines and the index of the line it reads next.
$script:yaml = @()
$script:at = 0

function Stop-Reading {
    param([string] $Message, [int] $Line = ($script:at + 1))

    $failure = New-Object System.FormatException($Message)
    $failure.Data['Line'] = $Line
    throw $failure
}

function Get-Indent {
    param([string] $Line)

    $Line.Length - $Line.TrimStart(' ').Length
}

function Skip-Insignificant {
    while($script:at -lt $script:yaml.Length) {
        $text = $script:yaml[$script:at].Trim()
        if($text.Length -gt 0 -and -not $text.StartsWith('#')) {
            if($script:yaml[$script:at] -match '^ *\t') {
                Stop-Reading 'a tab indents this line'
            }
            return
        }
        $script:at++
    }
}

function New-Scalar {
    param([AllowEmptyString()] [string] $Text, [int] $Line, [string] $Style = 'plain')

    [pscustomobject]@{ Kind = 'Scalar'; Line = $Line; Text = $Text; Style = $Style; Entries = $null }
}

function New-Mapping {
    param([int] $Line)

    [pscustomobject]@{ Kind = 'Mapping'; Line = $Line; Text = $null; Style = $null; Entries = (New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)) }
}

function New-Sequence {
    param([int] $Line)

    [pscustomobject]@{ Kind = 'Sequence'; Line = $Line; Text = $null; Style = $null; Entries = (New-Object System.Collections.Generic.List[object]) }
}

# Fails when the value that ended on the line before goes on, indented deeper than its key or item.
function Assert-Ended {
    param([int] $Indent)

    Skip-Insignificant
    if($script:at -lt $script:yaml.Length -and (Get-Indent $script:yaml[$script:at]) -gt $Indent) {
        Stop-Reading 'a value goes on over this line, and the check reads none over several lines'
    }
}

# A value written on its key's or its item's line: quoted, a one-line list, {} or plain, with its comment dropped.
function Read-Inline {
    param([string] $Text, [int] $Line)

    if($Text -match '^"(?<inner>(?:[^"\\]|\\["\\/])*)"[ ]*(?:#.*)?$') {
        return New-Scalar ($Matches['inner'] -replace '\\(["\\/])', '$1') $Line 'double'
    }
    if($Text -match '^''(?<inner>(?:[^'']|'''')*)''[ ]*(?:#.*)?$') {
        return New-Scalar ($Matches['inner'].Replace("''", "'")) $Line 'single'
    }
    if($Text -match '^\[(?<inner>[^\[\]{}"''#]*)\][ ]*(?:#.*)?$') {
        $sequence = New-Sequence $Line
        foreach($item in $Matches['inner'].Split(',')) {
            if($item.Trim().Length -gt 0) {
                $sequence.Entries.Add((New-Scalar $item.Trim() $Line))
            }
        }
        return $sequence
    }
    if($Text -match '^\{[ ]*\}[ ]*(?:#.*)?$') {
        return New-Mapping $Line
    }
    if($Text -match '^["''\[\]{}&*!%@`|>]') {
        Stop-Reading "it reads no value that starts with $($Text[0])" $Line
    }
    New-Scalar (($Text -replace '[ \t]+#.*$', '').Trim()) $Line
}

# A literal (|) or folded (>) block: the lines after its key indented deeper than the key.
function Read-Block {
    param([int] $Indent, [string] $Header, [int] $Line)

    if($Header -notmatch '^(?<style>[|>])(?<flags>[1-9]?[+-]?|[+-][1-9]?)[ ]*(?:#.*)?$') {
        Stop-Reading "it reads no block that starts with $Header" $Line
    }
    $style = 'literal'
    if($Matches['style'] -eq '>') {
        $style = 'folded'
    }
    $contentIndent = -1
    $digit = $Matches['flags'] -replace '[^1-9]', ''
    if($digit.Length -gt 0) {
        $contentIndent = $Indent + [int]$digit
    }
    $lines = New-Object System.Collections.Generic.List[string]
    while($script:at -lt $script:yaml.Length) {
        $next = $script:yaml[$script:at]
        if($next.Trim().Length -eq 0) {
            $lines.Add('')
        } else {
            $nextIndent = Get-Indent $next
            if($nextIndent -le $Indent) {
                break
            }
            if($contentIndent -lt 0) {
                $contentIndent = $nextIndent
            }
            if($nextIndent -lt $contentIndent) {
                Stop-Reading 'this line of a block is indented less than its first line'
            }
            $lines.Add($next.Substring($contentIndent))
        }
        $script:at++
    }
    New-Scalar ($lines -join "`n") $Line $style
}

function Read-Value {
    param([int] $Indent, [AllowNull()] [string] $Rest, [int] $Line)

    $text = ''
    if($null -ne $Rest) {
        $text = $Rest.Trim()
    }
    if($text.Length -eq 0 -or $text.StartsWith('#')) {
        Skip-Insignificant
        if($script:at -lt $script:yaml.Length) {
            $next = $script:yaml[$script:at]
            $nextIndent = Get-Indent $next
            if($nextIndent -gt $Indent) {
                return Read-Node ($Indent + 1)
            }
            if($nextIndent -eq $Indent -and $next.Substring($Indent) -match '^-( |$)') {
                return Read-Sequence $Indent
            }
        }
        return New-Scalar '' $Line 'empty'
    }
    if($text -match '^[|>]') {
        return Read-Block $Indent $text $Line
    }
    $value = Read-Inline $text $Line
    Assert-Ended $Indent
    $value
}

function Read-Mapping {
    param([int] $Indent)

    $mapping = New-Mapping ($script:at + 1)
    while($true) {
        Skip-Insignificant
        if($script:at -ge $script:yaml.Length) {
            break
        }
        $line = $script:yaml[$script:at]
        $lineIndent = Get-Indent $line
        if($lineIndent -lt $Indent) {
            break
        }
        if($lineIndent -gt $Indent) {
            Stop-Reading 'this line is indented deeper than the keys around it'
        }
        if($line.Substring($Indent) -notmatch $keyPattern) {
            Stop-Reading 'this line holds no key: value'
        }
        $key = $Matches['key']
        $rest = $Matches['rest']
        if($key.StartsWith('"') -or $key.StartsWith("'")) {
            $key = $key.Substring(1, $key.Length - 2)
        }
        if($mapping.Entries.Contains($key)) {
            Stop-Reading "the key $key is given twice"
        }
        $keyLine = $script:at + 1
        $script:at++
        $mapping.Entries[$key] = Read-Value $Indent $rest $keyLine
    }
    $mapping
}

function Read-Sequence {
    param([int] $Indent)

    $sequence = New-Sequence ($script:at + 1)
    while($true) {
        Skip-Insignificant
        if($script:at -ge $script:yaml.Length) {
            break
        }
        $line = $script:yaml[$script:at]
        $lineIndent = Get-Indent $line
        if($lineIndent -gt $Indent) {
            Stop-Reading 'this line is indented deeper than the items around it'
        }
        if($lineIndent -lt $Indent -or $line.Substring($Indent) -notmatch '^-( |$)') {
            break
        }
        # The item starts after its dash, as if the dash were a space.
        $script:yaml[$script:at] = $line.Substring(0, $Indent) + ' ' + $line.Substring($Indent + 1)
        $sequence.Entries.Add((Read-Node ($Indent + 1)))
    }
    $sequence
}

# The value that starts on the next significant line, indented at least this deep.
function Read-Node {
    param([int] $MinimumIndent)

    Skip-Insignificant
    if($script:at -ge $script:yaml.Length -or (Get-Indent $script:yaml[$script:at]) -lt $MinimumIndent) {
        return New-Scalar '' ($script:at + 1) 'empty'
    }
    $line = $script:yaml[$script:at]
    $indent = Get-Indent $line
    $text = $line.Substring($indent)
    if($text -match '^-( |$)') {
        return Read-Sequence $indent
    }
    if($text -match $keyPattern) {
        return Read-Mapping $indent
    }
    $value = Read-Inline $text ($script:at + 1)
    $script:at++
    Assert-Ended $indent
    $value
}

function Read-Workflow {
    param([string] $Path)

    $script:yaml = [System.IO.File]::ReadAllText($Path, $utf8).Replace("`r`n", "`n").Split([char]"`n")
    $script:at = 0
    Skip-Insignificant
    if($script:at -lt $script:yaml.Length -and $script:yaml[$script:at].TrimEnd() -ceq '---') {
        $script:at++
    }
    $document = Read-Node 0
    Skip-Insignificant
    if($script:at -lt $script:yaml.Length) {
        Stop-Reading 'this line is outside the workflow''s keys'
    }
    if($document.Kind -ne 'Mapping') {
        Stop-Reading 'a workflow is a mapping of keys' 1
    }
    $document
}

function Get-Entry {
    param($Node, [string] $Key)

    if($null -ne $Node -and $Node.Kind -eq 'Mapping' -and $Node.Entries.Contains($Key)) {
        return $Node.Entries[$Key]
    }
    $null
}

function Test-EveryPullRequest {
    param($On)

    if($null -eq $On) {
        return $false
    }
    if($On.Kind -eq 'Scalar') {
        return $On.Style -ne 'empty' -and $On.Text -ceq 'pull_request'
    }
    if($On.Kind -eq 'Sequence') {
        return @($On.Entries | Where-Object { $_.Kind -eq 'Scalar' -and $_.Text -ceq 'pull_request' }).Length -gt 0
    }
    $trigger = Get-Entry $On 'pull_request'
    if($null -eq $trigger) {
        return $false
    }
    if($trigger.Kind -eq 'Mapping') {
        return $trigger.Entries.Count -eq 0
    }
    $trigger.Kind -eq 'Scalar' -and ($trigger.Style -eq 'empty' -or ($trigger.Style -eq 'plain' -and @('null', '~') -ccontains $trigger.Text))
}

# Whether a job or a step runs whenever the steps before it pass: it has no if:, or one that checks only the status.
function Test-Unconditional {
    param($Node)

    $condition = Get-Entry $Node 'if'
    if($null -eq $condition) {
        return $true
    }
    if($condition.Kind -ne 'Scalar') {
        return $false
    }
    $text = $condition.Text.Trim()
    if($text -match '^\$\{\{(?<inner>.*)\}\}$') {
        $text = $Matches['inner'].Trim()
    }
    @('success()', '!cancelled()', 'always()') -ccontains $text
}

# Whether a job's or a step's failure fails what holds it.
function Test-FailsOnFailure {
    param($Node)

    $value = Get-Entry $Node 'continue-on-error'
    $null -eq $value -or ($value.Kind -eq 'Scalar' -and $value.Text -ceq 'false')
}

function Format-Count {
    param([int] $Count, [string] $One, [string] $Many)

    if($Count -eq 1) {
        return "1 $One"
    }
    "$Count $Many"
}

function Write-Finding {
    param([string] $Kind, [string] $Path, [int] $Line, [string] $Message)

    if($GitHubAnnotations) {
        Write-Host "::$Kind file=$Path,line=$Line,title=workflow-coverage::$Message"
    } else {
        Write-Host "${Path}:${Line}: workflow-coverage: $Message"
    }
}

$scripts = @(Get-ChildItem -LiteralPath $github -Recurse -File -Filter 'Test-*.ps1' | ForEach-Object { $_.FullName.Substring($Root.Length + 1).Replace('\', '/') } | Sort-Object)
$named = @{}
$commands = @{}
foreach($testScript in $scripts) {
    $path = [regex]::Escape($testScript)
    $named[$testScript] = New-Object System.Text.RegularExpressions.Regex('(?<![\w./-])(?:\./)?' + $path + '(?![\w.-])')
    $commands[$testScript] = New-Object System.Text.RegularExpressions.Regex('^(?:\./)?' + $path + '(?:[ \t]+[^;&|<>`#]*)?$')
}

$proven = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
$nearMisses = New-Object System.Collections.Generic.List[object]
$workflowFiles = @()
if(Test-Path -LiteralPath $workflows) {
    $workflowFiles = @(Get-ChildItem -LiteralPath $workflows -File | Where-Object { $_.Extension -ceq '.yml' -or $_.Extension -ceq '.yaml' } | Sort-Object Name)
}
foreach($workflow in $workflowFiles) {
    $display = $workflow.FullName.Substring($Root.Length + 1).Replace('\', '/')
    try {
        $document = Read-Workflow $workflow.FullName
    } catch [System.FormatException] {
        Write-Finding 'warning' $display $_.Exception.Data['Line'] "the check cannot read this workflow, so none of its steps counts: $($_.Exception.Message)"
        continue
    }
    $workflowReason = $null
    if(-not (Test-EveryPullRequest (Get-Entry $document 'on'))) {
        $workflowReason = 'its workflow does not run on every pull request'
    }
    $jobs = Get-Entry $document 'jobs'
    if($null -eq $jobs -or $jobs.Kind -ne 'Mapping') {
        continue
    }
    foreach($job in $jobs.Entries.Values) {
        $steps = Get-Entry $job 'steps'
        if($null -eq $steps -or $steps.Kind -ne 'Sequence') {
            continue
        }
        $jobReason = $workflowReason
        if($null -eq $jobReason -and -not (Test-Unconditional $job)) {
            $jobReason = "its job's if: can skip it"
        }
        if($null -eq $jobReason -and -not (Test-FailsOnFailure $job)) {
            $jobReason = 'its job can fail without failing the workflow (continue-on-error)'
        }
        foreach($step in $steps.Entries) {
            $run = Get-Entry $step 'run'
            if($null -eq $run -or $run.Kind -ne 'Scalar') {
                continue
            }
            $lines = @($run.Text.Split([char]"`n") | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 -and -not $_.StartsWith('#') })
            foreach($testScript in $scripts) {
                if(-not $named[$testScript].IsMatch($run.Text)) {
                    continue
                }
                $reason = $jobReason
                if($null -eq $reason -and -not (Test-Unconditional $step)) {
                    $reason = 'its if: can skip it'
                }
                if($null -eq $reason -and -not (Test-FailsOnFailure $step)) {
                    $reason = 'it can fail without failing its job (continue-on-error)'
                }
                if($null -eq $reason -and $run.Style -eq 'folded') {
                    $reason = 'its run: is a folded block, which joins its lines into one command'
                }
                if($null -eq $reason -and $lines.Length -gt 1) {
                    $reason = 'its run: holds more than one command'
                }
                if($null -eq $reason -and ($lines.Length -eq 0 -or -not $commands[$testScript].IsMatch($lines[0]))) {
                    $reason = 'its run: does not start the script as its command'
                }
                if($null -eq $reason) {
                    [void]$proven.Add($testScript)
                } else {
                    $nearMisses.Add([pscustomobject]@{ Script = $testScript; Path = $display; Line = $step.Line; Reason = $reason })
                }
            }
        }
    }
}

$unrun = @($scripts | Where-Object { -not $proven.Contains($_) })
foreach($testScript in $unrun) {
    foreach($miss in @($nearMisses | Where-Object { $_.Script -ceq $testScript })) {
        Write-Finding 'error' $miss.Path $miss.Line "this step names $testScript, but $($miss.Reason)"
    }
    Write-Finding 'error' $testScript 1 'no step of a workflow runs this test script on every pull request'
}
if($unrun.Length -gt 0) {
    Write-Host "$($unrun.Length) of $($scripts.Length) test scripts under .github run on no pull request."
    exit 1
}
Write-Host "Every test script under .github runs on every pull request: $(Format-Count $scripts.Length 'script' 'scripts') in $(Format-Count $workflowFiles.Length 'workflow' 'workflows')."
exit 0
