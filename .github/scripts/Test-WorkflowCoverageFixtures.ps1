<#
.SYNOPSIS
    Proves the workflow coverage check against small repositories it writes.

.DESCRIPTION
    Each case writes test scripts and one workflow into a .github folder of a temporary directory, runs
    Test-WorkflowCoverage.ps1 on it, and fails unless the check exits as the case states and prints each line the case
    names. The cases hold each form of a step that proves a pull request runs a script, and each near miss that proves
    nothing. The temporary directories are deleted, even after a failure.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$check = Join-Path $PSScriptRoot 'Test-WorkflowCoverage.ps1'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$failures = New-Object System.Collections.Generic.List[string]
$directories = New-Object System.Collections.Generic.List[string]
$workflowPath = '.github/workflows/check.yml'
$scriptA = '.github/scripts/Test-A.ps1'
$unrun = 'workflow-coverage: no step of a workflow runs this test script on every pull request'

# A workflow on every pull request with one job, its job keys and its steps given as lines, which the workflow indents
# under the job and under steps:.
function New-Workflow {
    param(
        [string[]] $On = @('on:', '  pull_request:'),
        [string[]] $Job = @(),
        [string[]] $Steps = @("- run: ./$scriptA")
    )

    $lines = @('name: Fixture') + $On + @('jobs:', '  check:', '    runs-on: ubuntu-latest') + @($Job | ForEach-Object { '    ' + $_ }) + @('    steps:') + @($Steps | ForEach-Object { '      ' + $_ })
    ($lines -join "`n") + "`n"
}

# The 1-based line of a workflow that holds this text.
function Get-Line {
    param([string] $Workflow, [string] $Text)

    $lines = $Workflow.Split([char]"`n")
    for($index = 0; $index -lt $lines.Length; $index++) {
        if($lines[$index].Contains($Text)) {
            return $index + 1
        }
    }
    throw "The workflow has no line holding '$Text'."
}

# A near miss as the check names it: the step's line, the script and the reason.
function Get-NearMiss {
    param([string] $Workflow, [string] $StepText, [string] $Reason, [string] $Script = $scriptA)

    "${workflowPath}:$(Get-Line $Workflow $StepText): workflow-coverage: this step names $Script, but $Reason"
}

function Test-Case {
    param(
        [string] $Label,
        [string] $Workflow,
        [int] $ExitCode,
        [string[]] $Prints = @(),
        [string[]] $Scripts = @($scriptA)
    )

    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('workflow-coverage-' + [Guid]::NewGuid().ToString('N'))
    $directories.Add($root)
    foreach($script in $Scripts) {
        $file = Join-Path $root $script
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $file))
        [System.IO.File]::WriteAllText($file, "exit 0`n", $utf8)
    }
    if($Workflow.Length -gt 0) {
        $file = Join-Path $root $workflowPath
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $file))
        [System.IO.File]::WriteAllText($file, $Workflow, $utf8)
    }
    $global:LASTEXITCODE = 0
    $output = @(& $check -Root $root *>&1 | ForEach-Object { "$_" })
    $exit = $LASTEXITCODE
    $problems = New-Object System.Collections.Generic.List[string]
    if($exit -ne $ExitCode) {
        $problems.Add("exit $exit, not $ExitCode")
    }
    foreach($line in $Prints) {
        $count = @($output | Where-Object { $_ -ceq $line }).Length
        if($count -ne 1) {
            $problems.Add("'$line' is printed $count times, not once")
        }
    }
    if($problems.Count -eq 0) {
        Write-Host "PASS  $Label"
        return
    }
    $failures.Add($Label)
    Write-Host "FAIL  $Label"
    foreach($problem in $problems) {
        Write-Host "      $problem"
    }
    foreach($line in $output) {
        Write-Host "      | $line"
    }
}

try {
    # Each form of a step that proves a pull request runs the script.
    $passes = "Every test script under .github runs on every pull request: 1 script in 1 workflow."
    Test-Case 'an inline run' (New-Workflow) 0 @($passes)
    Test-Case 'a path without ./ and with arguments' (New-Workflow -Steps @("- run: $scriptA -GitHubAnnotations")) 0 @($passes)
    Test-Case 'a literal block with a comment and a blank line' (New-Workflow -Steps @('- name: A', '  shell: pwsh', '  run: |', '    # The one command:', '', "    ./$scriptA")) 0 @($passes)
    Test-Case 'a quoted run' (New-Workflow -Steps @("- run: './$scriptA'")) 0 @($passes)
    Test-Case 'an if: that only checks the status' (New-Workflow -Job @('if: success()', 'continue-on-error: false') -Steps @('- if: ${{ !cancelled() }}', "  run: ./$scriptA", '  continue-on-error: false', '- if: always()', "  run: ./$scriptA")) 0 @($passes)
    Test-Case 'triggers as a list' (New-Workflow -On @('on: [push, pull_request]')) 0 @($passes)
    Test-Case 'one trigger' (New-Workflow -On @('on: pull_request')) 0 @($passes)
    Test-Case 'steps at the indentation of their key' ((@('on:', '  pull_request:', '  push:', '    branches: [main]', 'jobs:', '  check:', '    runs-on: ubuntu-latest', '    steps:', '    - uses: actions/checkout@v5 # pinned', '      with:', '        persist-credentials: false', "    - run: ./$scriptA") -join "`n") + "`n") 0 @($passes)

    # Each near miss, which proves nothing.
    Test-Case 'no workflow' '' 1 @("${scriptA}:1: $unrun", '1 of 1 test scripts under .github run on no pull request.')
    Test-Case 'no step names it' (New-Workflow -Steps @('- run: echo nothing')) 1 @("${scriptA}:1: $unrun")
    $workflow = New-Workflow -On @('on: workflow_dispatch')
    Test-Case 'a manual trigger alone' $workflow 1 @((Get-NearMiss $workflow "- run: ./$scriptA" 'its workflow does not run on every pull request'), "${scriptA}:1: $unrun")
    $workflow = New-Workflow -On @('on:', '  pull_request:', '    types: [labeled]')
    Test-Case 'a filtered pull request trigger' $workflow 1 @((Get-NearMiss $workflow "- run: ./$scriptA" 'its workflow does not run on every pull request'))
    $workflow = New-Workflow -Job @("if: github.event_name == 'push'")
    Test-Case 'a job if:' $workflow 1 @((Get-NearMiss $workflow "- run: ./$scriptA" "its job's if: can skip it"))
    $workflow = New-Workflow -Job @('continue-on-error: true')
    Test-Case 'a job that may fail' $workflow 1 @((Get-NearMiss $workflow "- run: ./$scriptA" 'its job can fail without failing the workflow (continue-on-error)'))
    $workflow = New-Workflow -Steps @('- if: false', "  run: ./$scriptA")
    Test-Case 'a step if:' $workflow 1 @((Get-NearMiss $workflow '- if: false' 'its if: can skip it'))
    $workflow = New-Workflow -Steps @("- run: ./$scriptA", '  continue-on-error: true')
    Test-Case 'a step that may fail' $workflow 1 @((Get-NearMiss $workflow "- run: ./$scriptA" 'it can fail without failing its job (continue-on-error)'))
    $workflow = New-Workflow -Steps @('- run: |', "    # ./$scriptA")
    Test-Case 'a commented command' $workflow 1 @((Get-NearMiss $workflow '- run: |' 'its run: does not start the script as its command'))
    $workflow = New-Workflow -Steps @("- run: echo ./$scriptA is skipped")
    Test-Case 'an echo of the path' $workflow 1 @((Get-NearMiss $workflow '- run: echo' 'its run: does not start the script as its command'))
    $workflow = New-Workflow -Steps @("- run: ./$scriptA || true")
    Test-Case 'a command that ignores its failure' $workflow 1 @((Get-NearMiss $workflow '- run: ./' 'its run: does not start the script as its command'))
    $workflow = New-Workflow -Steps @('- run: |', "    ./$scriptA", '    echo done')
    Test-Case 'two commands' $workflow 1 @((Get-NearMiss $workflow '- run: |' 'its run: holds more than one command'))
    $workflow = New-Workflow -Steps @('- run: >-', "    ./$scriptA")
    Test-Case 'a folded block' $workflow 1 @((Get-NearMiss $workflow '- run: >-' 'its run: is a folded block, which joins its lines into one command'))
    Test-Case 'a commented step' (New-Workflow -Steps @('- run: echo first', "# - run: ./$scriptA")) 1 @("${scriptA}:1: $unrun")
    $workflow = New-Workflow -Steps @('- &step', "  run: ./$scriptA")
    Test-Case 'a workflow the check cannot read' $workflow 1 @("${workflowPath}:$(Get-Line $workflow '- &step'): workflow-coverage: the check cannot read this workflow, so none of its steps counts: it reads no value that starts with &", "${scriptA}:1: $unrun")
    Test-Case 'a script in a deeper folder' (New-Workflow) 1 @(('.github/walkthrough/fixtures/Test-B.ps1:1: ' + $unrun), '1 of 2 test scripts under .github run on no pull request.') -Scripts @($scriptA, '.github/walkthrough/fixtures/Test-B.ps1')

    # A manual workflow whose steps skip one script, comment another out and echo the third.
    $workflow = New-Workflow -On @('on: workflow_dispatch') -Steps @('- if: false', '  run: ./.github/scripts/Test-A.ps1', '- run: |', '    # ./.github/scripts/Test-B.ps1', '- run: echo ./.github/scripts/Test-C.ps1 is skipped')
    Test-Case 'a manual workflow that skips, comments out and echoes' $workflow 1 @(('.github/scripts/Test-A.ps1:1: ' + $unrun), ('.github/scripts/Test-B.ps1:1: ' + $unrun), ('.github/scripts/Test-C.ps1:1: ' + $unrun), '3 of 3 test scripts under .github run on no pull request.') -Scripts @('.github/scripts/Test-A.ps1', '.github/scripts/Test-B.ps1', '.github/scripts/Test-C.ps1')
} finally {
    foreach($directory in $directories) {
        if(Test-Path -LiteralPath $directory) {
            Remove-Item -LiteralPath $directory -Recurse -Force
        }
    }
}

Write-Host ''
if($failures.Count -gt 0) {
    Write-Host "$($failures.Count) workflow coverage cases failed: $($failures -join ', ')"
    exit 1
}
Write-Host 'Every workflow coverage case has its stated outcome.'
exit 0
