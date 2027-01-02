<#
.SYNOPSIS
Walks every fixture page and checks each transcript, so a change to the walker shows what it broke.

.DESCRIPTION
Each case walks one page of fixtures/pages with one profile and checks the walk's exit code, the transcript lines that
must appear exactly once, the text that must never appear and the order of the blocks. The cases without Docker run
always. The Docker cases run when -Image names a server image: they walk a server container on -Port and a compose
project on -ComposePort, each with its Studio port on -StudioPort and -ComposeStudioPort, with the profiles in
../profiles, and check with docker afterwards that nothing those profiles name is left behind, and that a walk leaves
alone a volume it finds already there.

Every transcript is kept in -OutputDirectory, and the script exits with 0 when every case passed. -Only runs the
cases whose label matches a wildcard, such as 'twins*'.

.EXAMPLE
./Test-Walkthrough.ps1 -Image example/mnemic-server:test -Name walk-fixture -Port 15830 -ComposePort 15831 -StudioPort 15832 -ComposeStudioPort 15833
#>
[CmdletBinding()]
param(
    [string] $Image,

    [ValidatePattern('^[a-z0-9][a-z0-9-]*$')]
    [string] $Name = 'walk-fixture',

    [ValidateRange(1024, 65535)]
    [int] $Port = 15830,

    [ValidateRange(1024, 65535)]
    [int] $ComposePort = 15831,

    [ValidateRange(1024, 65535)]
    [int] $StudioPort = 15832,

    [ValidateRange(1024, 65535)]
    [int] $ComposeStudioPort = 15833,

    [string] $OutputDirectory,

    [string] $Only = '*'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$utf8 = New-Object System.Text.UTF8Encoding($false)
$walker = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../Invoke-Walkthrough.ps1'))
$pages = Join-Path $PSScriptRoot 'pages'
$fixtureProfiles = Join-Path $PSScriptRoot 'profiles'
$profiles = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../profiles'))
$powershell = (Get-Process -Id $PID).Path
if([string]::IsNullOrEmpty($OutputDirectory)) {
    $OutputDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ('walkthrough-fixtures-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture))
}
$null = New-Item -ItemType Directory -Path $OutputDirectory -Force

# The walker names a page by its path in its repository; the checks name it the same way.
function Get-DisplayPath {
    param([string] $FullPath)

    $directory = [System.IO.Path]::GetDirectoryName($FullPath)
    while(-not [string]::IsNullOrEmpty($directory)) {
        if(Test-Path -LiteralPath (Join-Path $directory '.git')) {
            $root = $directory.TrimEnd('\', '/')
            return $FullPath.Substring($root.Length + 1).Replace('\', '/')
        }
        $directory = [System.IO.Path]::GetDirectoryName($directory)
    }
    $FullPath.Replace('\', '/')
}

Import-Module (Join-Path $PSScriptRoot '../CommandLine.psm1') -Force

# A page of fixtures/pages by its name there, or a page the script writes by its full path.
function Get-PagePath {
    param([string] $Page)

    [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($pages, $Page))
}

# The 1-based line of a page that reads exactly this text, trimmed: the last such line, which on a page that shows a
# file and then prints it is the printed one.
function Get-PageLine {
    param([string] $Page, [string] $Text)

    $lines = [System.IO.File]::ReadAllText((Get-PagePath $Page), $utf8).Replace("`r`n", "`n").Split([char]"`n")
    for($index = $lines.Length - 1; $index -ge 0; $index--) {
        if($lines[$index].Trim() -ceq $Text) {
            return $index + 1
        }
    }
    throw "The fixture page $Page has no line '$Text'."
}

function Get-Occurrences {
    param([string] $Text, [string] $Value)

    $count = 0
    $position = $Text.IndexOf($Value, [System.StringComparison]::Ordinal)
    while($position -ge 0) {
        $count++
        $position = $Text.IndexOf($Value, $position + $Value.Length, [System.StringComparison]::Ordinal)
    }
    $count
}

function Test-DockerName {
    param([string] $Kind, [string] $Value)

    $arguments = switch($Kind) {
        'container' { @('ps', '-a', '--format', '{{.Names}}') }
        'volume' { @('volume', 'ls', '--format', '{{.Name}}') }
        'network' { @('network', 'ls', '--format', '{{.Name}}') }
    }
    $names = @(& docker @arguments)
    if($LASTEXITCODE -ne 0) {
        throw "docker $($arguments -join ' ') failed."
    }
    $names -ccontains $Value
}

function New-Case {
    param(
        [string] $Label,
        [string] $Page,
        [string] $WalkProfile,
        [string[]] $Arguments = @(),
        [int] $ExitCode = 0,
        [string[]] $Once = @(),
        [string[]] $Never = @(),
        [string[]] $InOrder = @(),
        [string[]] $Matching = @(),
        [string[]] $NotMatching = @(),
        [switch] $Docker,
        [switch] $FindsBackground,
        [scriptblock] $Before,
        [scriptblock] $After
    )

    [pscustomobject]@{
        Label = $Label
        Page = $Page
        Profile = $WalkProfile
        Arguments = $Arguments
        ExitCode = $ExitCode
        Once = $Once
        Never = $Never
        InOrder = $InOrder
        Matching = $Matching
        NotMatching = $NotMatching
        Docker = [bool]$Docker
        FindsBackground = [bool]$FindsBackground
        Before = $Before
        After = $After
    }
}

function Show-Page {
    param([string] $Page)

    Get-DisplayPath (Get-PagePath $Page)
}

$plain = Join-Path $fixtureProfiles 'plain.json'
$cases = New-Object System.Collections.Generic.List[object]

$page = Show-Page 'order.md'
$cases.Add((New-Case 'block order' 'order.md' $plain `
    -InOrder @("Block 1, ${page}:5 (bash)", "Block 2, ${page}:9 (bash)", "Block 3, ${page}:15 (bash)") `
    -Once @("It prints, ${page}:$(Get-PageLine 'order.md' 'one'): matches", 'Result: passed (3 blocks run') `
    -Matching @('(?m)^Started: \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\r?$', '(?m)^  exit 0 after \d+\.\d s\r?$') `
    -NotMatching @('after \d+,\d s')))

# A profile's object may be empty, as a profile with nothing to clean up writes "cleanup": {}, which Set-StrictMode
# Latest reads in Windows PowerShell 5.1 too.
$cases.Add((New-Case 'an empty object in a profile' 'order.md' (Join-Path $fixtureProfiles 'empty-cleanup.json') `
    -Once @('Result: passed (3 blocks run')))

$page = Show-Page 'files.md'
$cases.Add((New-Case 'titled files' 'files.md' $plain `
    -Once @("File 1, ${page}:5: wrote config/app.yaml (2 lines)", "File 2, ${page}:12: wrote greet.sh (1 line)", "It prints, ${page}:$(Get-PageLine 'files.md' 'name: walkthrough'): matches", 'Result: passed (1 block run, 2 files written')))

$page = Show-Page 'no-run.md'
$cases.Add((New-Case 'no-run' 'no-run.md' $plain `
    -Once @("Block 1, ${page}:5 (bash): shown but not run (no-run)", 'this block must not run', 'nor must this one', "It prints, ${page}:$(Get-PageLine 'no-run.md' 'an output the walk never compares'): not compared, since the block does not run", "It prints, ${page}:$(Get-PageLine 'no-run.md' 'the next block runs'): matches", '2 blocks shown but not run (no-run)')))

$page = Show-Page 'output-match.md'
$cases.Add((New-Case 'an output match' 'output-match.md' $plain `
    -Once @("It prints, ${page}:$(Get-PageLine 'output-match.md' 'order <uuid>'): matches", "It prints, ${page}:$((Get-PageLine 'output-match.md' 'alone') - 1): matches", '2 outputs matched')))

$page = Show-Page 'output-mismatch.md'
$cases.Add((New-Case 'an output mismatch' 'output-mismatch.md' $plain -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine 'output-mismatch.md' 'ELE-2002: Nimbus speaker, 192.00'): the block's output does not match this line of the page", "Not reached: ${page}:17", 'Result: failed') `
    -Never @('a block after the failure')))

# The output grammar of .tooling/STYLE.md: the first section matches by every form the grammar names, and each later
# section, walked alone, fails at the line the grammar refuses.
$page = Show-Page 'placeholders.md'
$cases.Add((New-Case 'the output grammar' 'placeholders.md' $plain -Arguments @('-To', 'Every form') `
    -Once @("It prints, ${page}:$(Get-PageLine 'placeholders.md' 'uuid: <uuid>'): matches", '1 output matched', 'Result: passed (1 block run')))
# The transcript shows the printed lines as the walk compared them, so a control character inside a line, which would
# hide or break the line where a reader looks, shows by its code point.
function Get-StreamPattern {
    param([string] $Name, [string[]] $Lines)

    '(?m)^  ' + $Name + ':' + (@($Lines | ForEach-Object { '\r?\n    ' + [regex]::Escape($_) }) -join '') + '\r?$'
}
$noStderr = '(?m)^  stderr: none\r?$'
foreach($refused in @(
        @('A digit outside ASCII in an instant', 'arabic-indic instant: <instant>', 0, @()),
        @('A digit outside ASCII in a number', 'arabic-indic number: <n>', 0, @()),
        @('A fingerprint one digit short', 'short fingerprint: <fingerprint>', 0, @()),
        @('A fingerprint one digit long', 'long fingerprint: <fingerprint>', 0, @()),
        @('A letter past f in hexadecimal digits', 'hex: <hex>', 0, @()),
        @('A digit outside ASCII in hexadecimal digits', 'arabic-indic hex: <hex>', 0, @()),
        @('A zone by another name', 'central european: <instant>', 0, @()),
        @('An indented line of dots', 'first', 1, @()),
        @('A carriage return inside a line', 'carriage before', 0, @((Get-StreamPattern 'stdout' @('carriage before<U+000D>carriage after')), $noStderr)),
        @('Other white space at the end of a line', 'form feed at the end', 0, @((Get-StreamPattern 'stdout' @('form feed at the end<U+000C>')), $noStderr)),
        @('A vertical tab at the end of a line', 'vertical tab at the end', 0, @((Get-StreamPattern 'stdout' @('vertical tab at the end<U+000B>')), $noStderr)),
        @('A NUL at the end of a line', 'nul at the end', 0, @((Get-StreamPattern 'stdout' @('nul at the end<U+0000>')), $noStderr)))) {
    $cases.Add((New-Case "the output grammar: $($refused[0])" 'placeholders.md' $plain -Arguments @('-From', $refused[0], '-To', $refused[0]) -ExitCode 1 `
        -Once @("${page}:$((Get-PageLine 'placeholders.md' $refused[1]) + $refused[2]): the block's output does not match this line of the page", 'Result: failed') `
        -Matching $refused[3]))
}

# A carriage return inside a line of the page stays part of that line, as it does in what a block prints. The script
# writes this page rather than keeping it in fixtures/pages, where an editor or git could turn the carriage return
# into a line break.
$carriage = [string][char]13
$carriagePage = Join-Path $OutputDirectory 'carriage-return.md'
[System.IO.File]::WriteAllText($carriagePage, ((@(
            '# A carriage return inside a line of the page', '',
            '## The same carriage return', '',
            '```bash', "printf 'carriage before\rcarriage after\n'", '```', '',
            'It prints:', '',
            '```text', "carriage before${carriage}carriage after", '```', '',
            '## A line feed where the page has a carriage return', '',
            '```bash', "printf 'line before\nline after\n'", '```', '',
            'It prints:', '',
            '```text', "line before${carriage}line after", '```') -join "`n") + "`n"), $utf8)
$page = Show-Page $carriagePage
$cases.Add((New-Case 'the output grammar: a carriage return inside a line of the page' $carriagePage $plain -Arguments @('-To', 'The same carriage return') `
    -Once @("It prints, ${page}:$(Get-PageLine $carriagePage "carriage before${carriage}carriage after"): matches", 'Result: passed (1 block run') `
    -Matching @((Get-StreamPattern 'stdout' @('carriage before<U+000D>carriage after')), $noStderr)))
$cases.Add((New-Case 'the output grammar: a line feed where the page has a carriage return' $carriagePage $plain -Arguments @('-From', 'A line feed where the page has a carriage return') -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine $carriagePage "line before${carriage}line after"): the block's output does not match this line of the page", '| line before<U+000D>line after', 'Result: failed') `
    -Matching @((Get-StreamPattern 'stdout' @('line before', 'line after')), $noStderr)))

# A loop over the rows of a CSV, whose lines end with a carriage return: Git Bash drops the last one at the end of a
# command substitution, so only a second row shows the walk a row that keeps its carriage return.
$page = Show-Page 'carriage-return-rows.md'
$cases.Add((New-Case 'rows that end with a carriage return: removed' 'carriage-return-rows.md' $plain -Arguments @('-From', 'Two rows with their carriage returns removed', '-To', 'Two rows with their carriage returns removed') `
    -Once @("It prints, ${page}:$(Get-PageLine 'carriage-return-rows.md' '[shop]'): matches", 'Result: passed (1 block run') `
    -Matching @((Get-StreamPattern 'stdout' @('[shop]', '[inventory]')), $noStderr)))
$cases.Add((New-Case 'rows that end with a carriage return: kept' 'carriage-return-rows.md' $plain -Arguments @('-From', 'Two rows with their carriage returns kept', '-To', 'Two rows with their carriage returns kept') -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine 'carriage-return-rows.md' '[sales]'): the block's output does not match this line of the page", 'Result: failed') `
    -Matching @((Get-StreamPattern 'stdout' @('[sales<U+000D>]')), $noStderr)))

$page = Show-Page 'failure.md'
$cases.Add((New-Case 'a failing command' 'failure.md' $plain -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine 'failure.md' 'bash -c ''exit 2'''): the block exited with 2 at this line", 'after the failure', 'Result: failed')))

$page = Show-Page 'substitutions.md'
$cases.Add((New-Case 'the substitution listing' 'substitutions.md' (Join-Path $fixtureProfiles 'substitutions.json') `
    -Once @('1. "ghcr.io/mnemic/mnemic:1" becomes "example/server:test": 3 changes, lines 4, 10, 14', '2. "--name mnemic" becomes "--name walk-1": 2 changes, lines 4, 10', '3. "mnemic-data" becomes "walk-data": not used on this page', '4. "walk-1" becomes "chained": not used on this page', "It prints, ${page}:10: matches", "It prints, ${page}:$(Get-PageLine 'substitutions.md' 'docker run --name mnemic-replica -v my-mnemic-data:/d -v mnemic-data-backup:/b ghcr.io/mnemic/mnemic:10'): matches") `
    -Never @('docker run --name mnemic ghcr.io/mnemic/mnemic:1', 'docker pull ghcr.io/mnemic/mnemic:1', '--name chained', 'walk-1-replica', 'my-walk-data', 'walk-data-backup', 'example/server:test0')))

$page = Show-Page 'range.md'
$cases.Add((New-Case 'a range' 'range.md' $plain -Arguments @('-From', 'second', '-To', 'Second') `
    -Once @("Range: from 'Second' (${page}:9) to the end of 'Second' (${page}:9)", 'echo second', 'echo inside') `
    -Never @('echo first', 'echo third')))

$page = Show-Page 'refuse.md'
$cases.Add((New-Case 'a refusal' 'refuse.md' (Join-Path $fixtureProfiles 'refuse.json') -ExitCode 1 `
    -Once @("${page}:10: the profile refuses this line, which publishes the host's port 5150, where a reader's own server listens", 'Result: failed') `
    -Never @('Block 1,', 'a block before the refused one')))

# A cleanup list of two names keeps them apart: the profile lists every name before the refusal stops the walk.
$cases.Add((New-Case 'two names of each kind to clean up' 'refuse.md' (Join-Path $fixtureProfiles 'cleanup-lists.json') -ExitCode 1 `
    -Once @('Removed when the walk ends, whether it passes or fails: containers walk-list-1, walk-list-2; volumes walk-list-data, walk-list-backups; networks walk-list-a, walk-list-b; every container, volume and network labelled com.example.walk=one; every container, volume and network labelled com.example.walk=two', "${page}:10: the profile refuses this line, which publishes the host's port 5150, where a reader's own server listens", 'Result: failed') `
    -Never @('Block 1,', 'Cleanup of every name')))

$page = Show-Page 'retry.md'
$cases.Add((New-Case 'a retry' 'retry.md' (Join-Path $fixtureProfiles 'retry.json') `
    -InOrder @('attempt 1: exit 1', 'attempt 2: exit 1', 'attempt 3: exit 0') `
    -Once @("It prints, ${page}:$(Get-PageLine 'retry.md' 'ready after 3 attempts'): matches", 'Result: passed')))

$page = Show-Page 'shells.md'
# The script stays ASCII, which Windows PowerShell 5.1 reads without a byte order mark.
$euro = [string][char]0x20AC
$shellChecks = @("It prints, ${page}:$(Get-PageLine 'shells.md' 'hello from shop, count 3'): matches", "It prints, ${page}:$(Get-PageLine 'shells.md' "greetings, reader: prices in $euro"): matches", "    greetings, reader: prices in $euro", "It prints, ${page}:$(Get-PageLine 'shells.md' '2 items, the last second'): matches", 'Environment the profile sets: WALK_FROM_PROFILE=set by the profile', "It prints, ${page}:$(Get-PageLine 'shells.md' 'from the profile: [set by the profile]'): matches", "It prints, ${page}:$(Get-PageLine 'shells.md' 'from the profile: []'): matches", 'Result: passed (8 blocks run')
$environmentProfile = Join-Path $fixtureProfiles 'environment.json'
$cases.Add((New-Case 'bash shell state' 'shells.md' $environmentProfile -Once ($shellChecks + @(', each block in a new process under set -Eeuo pipefail')) -Never @('(powershell)')))
$cases.Add((New-Case 'PowerShell shell state' 'shells.md' $environmentProfile -Arguments @('-Shell', 'pwsh') -Once ($shellChecks + @("each block in a new process under `$ErrorActionPreference = 'Stop'")) -Never @('(bash)')))

$page = Show-Page 'twins.md'
$cases.Add((New-Case 'twins in bash' 'twins.md' $plain `
    -Once @("It prints, ${page}:$(Get-PageLine 'twins.md' 'bash alone sees 1'): matches", 'Result: passed (3 blocks run', '1 output matched') `
    -Never @('PowerShell alone sees 1', '(powershell)')))
$cases.Add((New-Case 'twins in PowerShell' 'twins.md' $plain -Arguments @('-Shell', 'pwsh') `
    -Once @("It prints, ${page}:$(Get-PageLine 'twins.md' 'PowerShell alone sees 1'): matches", 'Result: passed (3 blocks run', '1 output matched') `
    -Never @('bash alone sees 1', '(bash)')))

$page = Show-Page 'continued.md'
$cases.Add((New-Case 'a failing command over several lines' 'continued.md' $plain -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine 'continued.md' 'bash \'): the block exited with 2 at this line", 'Result: failed')))

# A process a block leaves running would write its marker file a few seconds later; the timeout case waits for that
# moment and checks that neither process wrote one. The walker finds a process a block left in the background through
# a job object on Windows and through /proc on Linux. macOS has neither, so the first case does not run there.
$findsBackground = [System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT -or (Test-Path -LiteralPath '/proc' -PathType Container)
$marker = (Join-Path $OutputDirectory 'marker').Replace('\', '/')
$markerProfile = Join-Path $fixtureProfiles 'background.json'
$markers = @("$marker.background", "$marker.timeout")
foreach($path in $markers) {
    if(Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force
    }
}
$page = Show-Page 'background.md'
$cases.Add((New-Case 'a process left in the background' 'background.md' $markerProfile -Arguments @('-Set', "marker=$marker") -FindsBackground `
    -Once @("It prints, ${page}:$(Get-PageLine 'background.md' 'started'): matches", 'the block left running: ', 'Result: passed (2 blocks run') `
    -Never @('Exception calling', 'could not be removed')))

$page = Show-Page 'timeout.md'
$cases.Add((New-Case 'a block that runs too long' 'timeout.md' $markerProfile -Arguments @('-Set', "marker=$marker", '-TimeoutSeconds', '3') -ExitCode 1 `
    -Once @("${page}:5: the block did not finish within 3 s", 'stopped after 3 s', 'Result: failed') `
    -Never @('Exception calling', 'could not be removed', 'exit 1 after') `
    -After {
        Start-Sleep -Seconds 8
        foreach($path in $markers) {
            if(Test-Path -LiteralPath $path) {
                Remove-Item -LiteralPath $path -Force
                throw "A process the walk should have stopped wrote $path."
            }
        }
    }))

# The shipped profiles' refusals need no Docker: a refused line stops the walk before Docker is asked anything.
function Get-RefusalChecks {
    param([string] $Page, [string[]] $Refused, [string[]] $Allowed)

    $display = Show-Page $Page
    [pscustomobject]@{
        Once = @($Refused | ForEach-Object { "${display}:$(Get-PageLine $Page $_): the profile refuses this line" }) + @('Result: failed')
        Never = @($Allowed | ForEach-Object { "${display}:$(Get-PageLine $Page $_): the profile refuses this line" }) + @('Block 1,', 'Cleanup of every name')
    }
}
# The substitution listing names each line a substitution changed, so a check of it pins where the profile maps a line.
function Get-SubstitutionCheck {
    param([string] $Page, [string] $Find, [string] $Replace, [string[]] $Lines)

    $numbers = @($Lines | ForEach-Object { Get-PageLine $Page $_ })
    $changes = '{0} changes' -f $numbers.Length
    $lineNoun = 'lines'
    if($numbers.Length -eq 1) {
        $changes = '1 change'
        $lineNoun = 'line'
    }
    '"{0}" becomes "{1}": {2}, {3} {4}' -f $Find, $Replace, $changes, $lineNoun, ($numbers -join ', ')
}

# Studio's port, 5152, is mapped and refused as the database port is, so a page that publishes or reaches Studio
# walks on the walk's own Studio port and never on a reader's.
function Get-StudioPortChecks {
    param([string] $Page, [string] $Port, [string[]] $Publishes, [string[]] $Connects, [object[]] $Mappings)

    $display = Show-Page $Page
    @($Publishes | ForEach-Object { "${display}:$(Get-PageLine $Page $_): the profile refuses this line, which publishes the host's port 5152, where a reader's own Studio listens" }) +
    @($Connects | ForEach-Object { "${display}:$(Get-PageLine $Page $_): the profile refuses this line, which connects to the host's port 5152, where a reader's own Studio listens" }) +
    @($Mappings | ForEach-Object { Get-SubstitutionCheck $Page $_[0] $_[1].Replace('{{studioport}}', $Port) $_[2] })
}

$refusedByContainer = @(
    'docker run -d --name mnemic-replica ghcr.io/mnemic/mnemic:1',
    'docker run -d ghcr.io/mnemic/mnemic:1',
    'docker create ghcr.io/mnemic/mnemic:1',
    'docker run -d --name mnemic -v mnemic-data-backup:/backup ghcr.io/mnemic/mnemic:1',
    'docker run -d --name mnemic --mount source=other-data,target=/data ghcr.io/mnemic/mnemic:1',
    'docker volume rm mnemic-data-backup',
    'docker volume create other-data',
    'docker rm -f mnemic-replica',
    'docker rm -f "$(docker ps -aq)"',
    'docker stop -t 5 mnemic-replica',
    'docker exec -e LEVEL=debug mnemic-replica mnemic-shell',
    'docker logs --tail 5 mnemic-replica',
    "docker inspect --format '{{.State.Status}}' mnemic-replica",
    'docker cp mnemic-replica:/data ./backup',
    'docker port mnemic-replica',
    'docker network create shop',
    'docker volume prune --force',
    'docker system prune',
    'docker pull ghcr.io/mnemic/mnemic',
    'docker pull ghcr.io/mnemic/mnemic:latest',
    'docker pull ghcr.io/mnemic/mnemic:10',
    'docker run -d --name mnemic -p 0.0.0.0:5150:5150 ghcr.io/mnemic/mnemic:1',
    'docker run -d --name mnemic -p 0.0.0.0:5152:5152 ghcr.io/mnemic/mnemic:1',
    'curl --insecure https://[::1]:5152/',
    'docker run --detach \')
$allowedByContainer = @(
    'docker run -d --name mnemic -p 127.0.0.1:5150:5150 -v mnemic-data:/data -e MNEMIC_ROOT_PASSWORD=change-this-local-password ghcr.io/mnemic/mnemic:1',
    'docker run -d \',
    '--name mnemic \',
    '-p 5150:5150 \',
    '-p 5152:5152 \',
    'docker run -d --name mnemic -p 127.0.0.1:5152:5152 -v mnemic-data:/data ghcr.io/mnemic/mnemic:1',
    'docker run -d --name mnemic --publish 5152:5152 ghcr.io/mnemic/mnemic:1',
    'curl --insecure https://localhost:5152/',
    'curl --insecure https://127.0.0.1:5152/',
    'docker run --rm ghcr.io/mnemic/mnemic:1 --version',
    'docker run --rm -v "$PWD/backup:/backup" -v mnemic-data:/data ghcr.io/mnemic/mnemic:1 --version',
    'docker exec -it mnemic mnemic-shell --database shop',
    "docker logs mnemic | grep 'listening'",
    'docker rm -f mnemic && docker volume rm mnemic-data',
    'docker stop mnemic',
    'docker cp mnemic:/data/backup ./backup',
    "docker inspect mnemic --format '{{range .Mounts}}{{.Name}} {{end}}'",
    'composer init --no-interaction --name example/shop',
    'curl -v https://example.com:443/',
    'docker volume ls',
    "export MNEMIC_URL='tcps://sa:change-this-local-password@localhost:5150/shop'",
    'docker rm -f --volumes mnemic')
$checks = Get-RefusalChecks 'refuse-container.md' $refusedByContainer $allowedByContainer
$studio = Get-StudioPortChecks 'refuse-container.md' $StudioPort `
    -Publishes @('docker run -d --name mnemic -p 0.0.0.0:5152:5152 ghcr.io/mnemic/mnemic:1') `
    -Connects @('curl --insecure https://[::1]:5152/') `
    -Mappings @(
        , @('127.0.0.1:5152:5152', '127.0.0.1:{{studioport}}:5152', @('docker run -d --name mnemic -p 127.0.0.1:5152:5152 -v mnemic-data:/data ghcr.io/mnemic/mnemic:1'))
        , @('-p 5152:5152', '-p 127.0.0.1:{{studioport}}:5152', @('-p 5152:5152 \'))
        , @('--publish 5152:5152', '--publish 127.0.0.1:{{studioport}}:5152', @('docker run -d --name mnemic --publish 5152:5152 ghcr.io/mnemic/mnemic:1'))
        , @('localhost:5152', 'localhost:{{studioport}}', @('curl --insecure https://localhost:5152/'))
        , @('127.0.0.1:5152', '127.0.0.1:{{studioport}}', @('curl --insecure https://127.0.0.1:5152/')))
$cases.Add((New-Case 'the container profile''s refusals' 'refuse-container.md' (Join-Path $profiles 'container.json') -Arguments @('-Set', "image=example/server:test,name=$Name-refuse,port=$Port,studioport=$StudioPort") -ExitCode 1 -Once ($checks.Once + $studio) -Never $checks.Never))
# A PowerShell walk reads a command continued by backticks as one line, as a bash walk reads one continued by backslashes.
$checks = Get-RefusalChecks 'refuse-container.md' @('docker run --detach `') @('docker run -d `', '--name mnemic `', '-p 127.0.0.1:5150:5150 `')
$cases.Add((New-Case 'the container profile''s refusals in PowerShell' 'refuse-container.md' (Join-Path $profiles 'container.json') -Arguments @('-Shell', 'pwsh', '-Set', "image=example/server:test,name=$Name-refuse,port=$Port,studioport=$StudioPort") -ExitCode 1 -Once $checks.Once -Never $checks.Never))

$refusedByCompose = @(
    'container_name: shop-server',
    'image: ghcr.io/mnemic/mnemic',
    'external: true',
    'name: shared-data',
    'docker compose -p shop up -d',
    'docker compose --file compose.yaml --project-name=shop up -d',
    'export COMPOSE_PROJECT_NAME=shop',
    'docker volume rm mnemic-data',
    'docker exec mnemic-mnemic-1 mnemic-shell',
    'docker run --rm ghcr.io/mnemic/mnemic:1 --version',
    'docker system prune --volumes',
    '- 5152:5152',
    'curl --insecure https://[::1]:5152/')
$allowedByCompose = @(
    'name: shop',
    'image: ghcr.io/mnemic/mnemic:1',
    '- "5150:5150"',
    '- "5152:5152"',
    '- "127.0.0.1:5152:5152"',
    '- mnemic-data:/data',
    'docker compose up -d',
    'docker compose logs --no-log-prefix mnemic',
    'docker compose exec -T mnemic mnemic-shell --version',
    'docker compose exec mnemic mkdir -p /backups/pre-upgrade',
    'docker compose down --volumes',
    'docker volume ls',
    'curl --insecure https://localhost:5152/',
    'curl --insecure https://127.0.0.1:5152/')
$checks = Get-RefusalChecks 'refuse-compose.md' $refusedByCompose $allowedByCompose
$studio = Get-StudioPortChecks 'refuse-compose.md' $ComposeStudioPort `
    -Publishes @('- 5152:5152') `
    -Connects @('curl --insecure https://[::1]:5152/') `
    -Mappings @(
        , @('"5152:5152"', '"127.0.0.1:{{studioport}}:5152"', @('- "5152:5152"'))
        , @('127.0.0.1:5152:5152', '127.0.0.1:{{studioport}}:5152', @('- "127.0.0.1:5152:5152"'))
        , @('localhost:5152', 'localhost:{{studioport}}', @('curl --insecure https://localhost:5152/'))
        , @('127.0.0.1:5152', '127.0.0.1:{{studioport}}', @('curl --insecure https://127.0.0.1:5152/')))
# The compose project's backups volume is named in the cleanup, beside its data volume.
$studio += "Removed when the walk ends, whether it passes or fails: containers $Name-refuse-mnemic-1; volumes $Name-refuse_mnemic-data, $Name-refuse_mnemic-backups; networks $Name-refuse_default; every container, volume and network labelled com.docker.compose.project=$Name-refuse"
$cases.Add((New-Case 'the compose profile''s refusals' 'refuse-compose.md' (Join-Path $profiles 'compose.json') -Arguments @('-Set', "image=example/server:test,name=$Name-refuse,port=$ComposePort,studioport=$ComposeStudioPort") -ExitCode 1 -Once ($checks.Once + $studio) -Never $checks.Never))

$containerProfile = Join-Path $profiles 'container.json'
$composeProfile = Join-Path $profiles 'compose.json'
$containerValues = "image=$Image,name=$Name,port=$Port,studioport=$StudioPort"
$composeName = "$Name-2"
$composeValues = "image=$Image,name=$composeName,port=$ComposePort,studioport=$ComposeStudioPort"
$composeFailureName = "$Name-3"
$assertNothingLeft = {
    foreach($pair in @(@('container', "$Name-1"), @('volume', "$Name-data"), @('container', "$composeName-mnemic-1"), @('volume', "${composeName}_mnemic-data"), @('network', "${composeName}_default"), @('container', "$composeFailureName-mnemic-1"), @('volume', "${composeFailureName}_mnemic-data"), @('volume', "${composeFailureName}_scratch"), @('network', "${composeFailureName}_default"))) {
        if(Test-DockerName $pair[0] $pair[1]) {
            throw "The $($pair[0]) $($pair[1]) is left behind."
        }
    }
}

$page = Show-Page 'docker.md'
$cases.Add((New-Case 'a server container' 'docker.md' $containerProfile -Arguments @('-Set', $containerValues) -Docker `
    -Once @("It prints, ${page}:$(Get-PageLine 'docker.md' '<instant> info MnemicServer: Mnemic server listening on 0.0.0.0:5150 (TLS)'): matches", "`$ docker ps -a --filter name=^$Name-1`$", "`$ docker volume ls --filter name=^$Name-data`$", 'Left behind: none', 'Result: passed (3 blocks run') `
    -After $assertNothingLeft))

$page = Show-Page 'docker-failure.md'
$cases.Add((New-Case 'cleanup after a failure' 'docker-failure.md' $containerProfile -Arguments @('-Set', $containerValues) -Docker -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine 'docker-failure.md' 'docker exec mnemic false'): the block exited with 1 at this line", "`$ docker rm --force --volumes $Name-1", "`$ docker volume rm --force $Name-data", "`$ docker ps -a --filter name=^$Name-1`$", "`$ docker volume ls --filter name=^$Name-data`$", 'Left behind: none', 'Result: failed') `
    -After $assertNothingLeft))

$page = Show-Page 'compose.md'
$cases.Add((New-Case 'a compose project' 'compose.md' $composeProfile -Arguments @('-Set', $composeValues) -Docker `
    -Once @("File 1, ${page}:5: wrote compose.yaml (12 lines)", "Environment the profile sets: COMPOSE_PROJECT_NAME=$composeName", "It prints, ${page}:$(Get-PageLine 'compose.md' '<instant> info MnemicServer: Mnemic server listening on 0.0.0.0:5150 (TLS)'): matches", "`$ docker network ls --filter name=^${composeName}_default`$", 'Left behind: none', 'Result: passed (3 blocks run') `
    -After $assertNothingLeft))

$page = Show-Page 'compose-failure.md'
$cases.Add((New-Case 'a compose project after a failure' 'compose-failure.md' $composeProfile -Arguments @('-Set', "image=$Image,name=$composeFailureName,port=$ComposePort,studioport=$ComposeStudioPort") -Docker -ExitCode 1 `
    -Once @("${page}:$(Get-PageLine 'compose-failure.md' 'docker compose exec -T mnemic false'): the block exited with 1 at this line", "`$ docker volume rm --force ${composeFailureName}_scratch", "`$ docker volume ls --filter label=com.docker.compose.project=$composeFailureName", 'Left behind: none', 'Result: failed') `
    -After $assertNothingLeft))

$cases.Add((New-Case 'an anonymous volume' 'docker-anonymous.md' $containerProfile -Arguments @('-Set', $containerValues) -Docker `
    -Once @("`$ docker rm --force --volumes $Name-1", 'Left behind: none', 'Result: passed (2 blocks run') `
    -After {
        # The image declares a volume for its databases and one for its backups, and the container gets an anonymous
        # volume for each.
        $volumes = @([regex]::Matches([System.IO.File]::ReadAllText($transcript, $utf8), '(?m)^    volume ([0-9a-f]{64})\s*$') | ForEach-Object { $_.Groups[1].Value })
        if($volumes.Count -eq 0) {
            throw 'The transcript names no anonymous volume of the container.'
        }
        $left = @($volumes | Where-Object { Test-DockerName 'volume' $_ })
        foreach($volume in $left) {
            $null = & docker volume rm $volume
        }
        if($left.Count -gt 0) {
            throw "The container's anonymous volumes $($left -join ', ') are left behind."
        }
        & $assertNothingLeft
    }))

$cases.Add((New-Case 'a volume another walk owns' 'docker.md' $containerProfile -Arguments @('-Set', $containerValues) -Docker -ExitCode 1 `
    -Once @("The volume $Name-data exists already: another walk with this profile is running, or one stopped before its cleanup.", 'Result: failed') `
    -Never @('Block 1,', 'Cleanup of every name') `
    -Before {
        $null = & docker volume create "$Name-data"
        if($LASTEXITCODE -ne 0) {
            throw "docker volume create $Name-data failed."
        }
    } `
    -After {
        $kept = Test-DockerName 'volume' "$Name-data"
        $null = & docker volume rm "$Name-data"
        if(-not $kept) {
            throw "The walk removed the volume $Name-data, which it found already there."
        }
        & $assertNothingLeft
    }))

# The walker and this script quote the arguments of a command line they start through the one
# ConvertTo-CommandLineArgument of ../CommandLine.psm1, held to the quoting cases of the mnemic repository's
# Scripts/Release/Tests/ReleaseScripts.Cases.ps1, whose ConvertTo-WindowsArgument this repository cannot import.
function Test-ArgumentQuoting {
    $problems = New-Object System.Collections.Generic.List[string]
    $quoter = Get-Command ConvertTo-CommandLineArgument -CommandType Function
    if($quoter.ModuleName -cne 'CommandLine') {
        $problems.Add('this script quotes through a ConvertTo-CommandLineArgument of its own, not the one of CommandLine.psm1')
    }
    $tokens = $null
    $errors = $null
    $syntax = [System.Management.Automation.Language.Parser]::ParseFile($walker, [ref] $tokens, [ref] $errors)
    $copies = @($syntax.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'ConvertTo-CommandLineArgument'
            }, $true))
    if($copies.Count -gt 0) {
        $problems.Add("Invoke-Walkthrough.ps1:$($copies[0].Extent.StartLineNumber) defines a ConvertTo-CommandLineArgument of its own, not the one of CommandLine.psm1")
    }
    foreach($quoting in @(
            @('plain', 'plain'),
            @('', '""'),
            @("FROM [A].[B] WHERE [C] = 'd' SELECT *", '"FROM [A].[B] WHERE [C] = ''d'' SELECT *"'),
            @('say "hi"', '"say \"hi\""'),
            @('C:\a b\', '"C:\a b\\"'),
            @('C:\a\b\', 'C:\a\b\'))) {
        $quoted = ConvertTo-CommandLineArgument $quoting[0]
        if($quoted -cne $quoting[1]) {
            $problems.Add("'$($quoting[0])' is quoted as $quoted, not $($quoting[1])")
        }
    }
    , $problems
}

$passed = 0
$failed = 0
$skipped = 0
$number = 0
if('argument quoting' -like $Only) {
    $problems = Test-ArgumentQuoting
    if($problems.Count -eq 0) {
        $passed++
        Write-Host 'PASS  argument quoting: one ConvertTo-CommandLineArgument, which quotes the 6 cases of the release scripts'
    } else {
        $failed++
        Write-Host 'FAIL  argument quoting'
        foreach($problem in $problems) {
            Write-Host "      $problem"
        }
    }
}
foreach($case in $cases) {
    $number++
    if($case.Label -notlike $Only) {
        continue
    }
    if($case.Docker -and [string]::IsNullOrEmpty($Image)) {
        $skipped++
        continue
    }
    if($case.FindsBackground -and -not $findsBackground) {
        Write-Host "SKIP  $($case.Label): the walker cannot find such a process on a system without /proc, such as macOS"
        continue
    }
    $transcript = Join-Path $OutputDirectory ('{0:D2}-{1}.txt' -f $number, ($case.Label -replace '[^A-Za-z0-9]+', '-'))
    $console = $transcript + '.console'
    $words = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $walker, '-Page', (Get-PagePath $case.Page), '-Profile', $case.Profile, '-Transcript', $transcript) + $case.Arguments
    $problems = New-Object System.Collections.Generic.List[string]
    try {
        if($null -ne $case.Before) {
            & $case.Before
        }
        $process = Start-Process -FilePath $powershell -ArgumentList (@($words | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join ' ') -RedirectStandardOutput $console -RedirectStandardError ($console + '.err') -NoNewWindow -PassThru
        $null = $process.Handle
        $process.WaitForExit()
        if($process.ExitCode -ne $case.ExitCode) {
            $problems.Add("exit $($process.ExitCode), not $($case.ExitCode); $([System.IO.File]::ReadAllText($console + '.err', $utf8).Trim())")
        }
        $text = ''
        if(Test-Path -LiteralPath $transcript) {
            $text = [System.IO.File]::ReadAllText($transcript, $utf8)
        } else {
            $problems.Add('no transcript')
        }
        foreach($value in $case.Once) {
            $count = Get-Occurrences $text $value
            if($count -ne 1) {
                $problems.Add("'$value' appears $count times, not once")
            }
        }
        foreach($value in $case.Never) {
            $count = Get-Occurrences $text $value
            if($count -ne 0) {
                $problems.Add("'$value' appears $count times, not never")
            }
        }
        foreach($pattern in $case.Matching) {
            if($text -notmatch $pattern) {
                $problems.Add("no line matches '$pattern'")
            }
        }
        foreach($pattern in $case.NotMatching) {
            if($text -match $pattern) {
                $problems.Add("'$($Matches[0])' matches '$pattern', which nothing may")
            }
        }
        $position = -1
        foreach($value in $case.InOrder) {
            $next = $text.IndexOf($value, $position + 1, [System.StringComparison]::Ordinal)
            if($next -le $position) {
                $problems.Add("'$value' is not after the line before it in the order")
            }
            $position = $next
        }
    } catch {
        $problems.Add($_.Exception.Message)
    } finally {
        if($null -ne $case.After) {
            try {
                & $case.After
            } catch {
                $problems.Add($_.Exception.Message)
            }
        }
    }
    $checks = $case.Once.Length + $case.Never.Length + $case.InOrder.Length + $case.Matching.Length + $case.NotMatching.Length + 1
    if($problems.Count -eq 0) {
        $passed++
        Write-Host ('PASS  {0}: exit {1} and {2} checks on {3}' -f $case.Label, $case.ExitCode, $checks, $transcript)
    } else {
        $failed++
        Write-Host ('FAIL  {0}: {1}' -f $case.Label, $transcript)
        foreach($problem in $problems) {
            Write-Host "      $problem"
        }
    }
}

$total = $passed + $failed
Write-Host ''
if($skipped -gt 0) {
    Write-Host "$passed of $total cases passed; $skipped Docker cases did not run, since no -Image names a server image."
} else {
    Write-Host "$passed of $total cases passed."
}
Write-Host "Transcripts: $OutputDirectory"
if($failed -gt 0) {
    exit 1
}
exit 0
