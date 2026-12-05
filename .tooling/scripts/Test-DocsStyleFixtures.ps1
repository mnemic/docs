<#
.SYNOPSIS
    Proves the style lint against its fixtures.

.DESCRIPTION
    Runs Test-DocsStyle.ps1 over the trees in .tooling/style-fixtures and fails unless each case below has
    its stated outcome:

    - clean/ passes with no baseline;
    - violations/ fails with exactly the path:line: rule lines of violations/expected.txt, and each
      failure is printed once;
    - ratchet/ passes against its committed baseline, rewriting that baseline changes no byte, and each
      edit a case makes to a copy of the tree passes or fails as the case states;
    - in small manuals a case writes of its own, a violation that stays with its page is not covered by
      another page's entry;
    - a relative -Root and -BaselineDirectory name places from PowerShell's location.

    The copies live in a temporary directory that the script deletes, even after a failure.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$lint = Join-Path $PSScriptRoot 'Test-DocsStyle.ps1'
$fixtures = Join-Path (Split-Path -Parent $PSScriptRoot) 'style-fixtures'
$utf8 = [System.Text.UTF8Encoding]::new($false)
$failures = [System.Collections.Generic.List[string]]::new()
$copies = [System.Collections.Generic.List[string]]::new()

function Invoke-Lint {
    param(
        [string] $Root,
        [hashtable] $Options = @{}
    )

    @(& $lint -Root $Root -PassThru @Options)
}

function Get-Location {
    param([object[]] $Results)

    @($Results | ForEach-Object { "$($_.Path):$($_.Line): $($_.Rule)" })
}

function Copy-Fixture {
    param([string] $Name)

    $copy = Join-Path ([System.IO.Path]::GetTempPath()) ("docs-style-" + [System.Guid]::NewGuid().ToString('N'))
    $copies.Add($copy)
    Copy-Item -LiteralPath (Join-Path $fixtures $Name) -Destination $copy -Recurse -Force
    $copy
}

# Writes a manual of the given pages, each a path relative to its root and the page's text, into a
# temporary directory.
function New-Tree {
    param([System.Collections.IDictionary] $Pages)

    $root = Join-Path ([System.IO.Path]::GetTempPath()) ("docs-style-" + [System.Guid]::NewGuid().ToString('N'))
    $copies.Add($root)
    foreach($page in $Pages.Keys) {
        $file = Join-Path $root $page
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $file))
        [System.IO.File]::WriteAllText($file, $Pages[$page], $utf8)
    }
    $root
}

function Read-Page {
    param([string] $Root, [string] $Page)

    [System.IO.File]::ReadAllText((Join-Path $Root $Page)).Replace("`r`n", "`n")
}

function Write-Page {
    param([string] $Root, [string] $Page, [string] $Text)

    [System.IO.File]::WriteAllText((Join-Path $Root $Page), $Text, $utf8)
}

# Returns the 1-based line of the first line of $Text that equals $Line.
function Get-LineNumber {
    param([string] $Text, [string] $Line)

    $lines = $Text.Split("`n")
    for($index = 0; $index -lt $lines.Length; $index++) {
        if($lines[$index] -ceq $Line) {
            return $index + 1
        }
    }
    throw "no line '$Line'"
}

# Compares the failures with the expected path:line: rule lines, and describes any difference.
function Compare-Location {
    param([object[]] $Results, [string[]] $Expected)

    $actual = @(Get-Location $Results)
    $missing = @($Expected | Where-Object { $actual -cnotcontains $_ })
    $unexpected = @($actual | Where-Object { $Expected -cnotcontains $_ })
    $problems = @()
    if($missing.Count -gt 0) {
        $problems += "missing: $($missing -join '; ')"
    }
    if($unexpected.Count -gt 0) {
        $problems += "unexpected: $($unexpected -join '; ')"
    }
    if($actual.Count -ne $Expected.Count -and $problems.Count -eq 0) {
        $problems += "expected $($Expected.Count) failures, got $($actual.Count): $($actual -join '; ')"
    }
    if($problems.Count -gt 0) {
        return $problems -join ' | '
    }
    $null
}

function Test-Case {
    param([string] $Name, [scriptblock] $Body)

    try {
        $problem = & $Body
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

$longSentence = 'This sentence runs past the forty words a guide allows, because it keeps adding clauses about the client, the server, the connection, the pool, the transaction and the retry rule until a reader loses the thread before the end arrives here.'
$otherLongSentence = 'A second long sentence also runs past the forty words a guide allows, because it keeps adding clauses about the client, the server, the connection, the pool, the transaction and the retry rule until a reader loses the thread at the end.'
$wideLine = 'shop, err := mnemic.Connect(ctx, "tcps://sa:change-this-local-password@localhost:5150/shop?fingerprint=" + fingerprint)'

try {
    Test-Case 'clean: every rule''s allowed form passes with no baseline' {
        $results = @(Invoke-Lint (Join-Path $fixtures 'clean'))
        if($results.Count -gt 0) {
            return "reported: $(($results | ForEach-Object { $_.Text }) -join '; ')"
        }
    }

    Test-Case 'violations: each violation fails at its path:line' {
        $root = Join-Path $fixtures 'violations'
        $expected = @([System.IO.File]::ReadAllLines((Join-Path $root 'expected.txt')) | Where-Object { $_.Trim() })
        $results = @(Invoke-Lint $root)
        foreach($result in $results) {
            Write-Host "      $($result.Text)"
        }
        Compare-Location $results $expected
    }

    Test-Case 'ratchet: the baselined violations pass' {
        $results = @(Invoke-Lint (Join-Path $fixtures 'ratchet'))
        if($results.Count -gt 0) {
            return "reported: $(($results | ForEach-Object { $_.Text }) -join '; ')"
        }
    }

    Test-Case 'ratchet: rewriting the baseline changes no byte' {
        $root = Copy-Fixture 'ratchet'
        $baseline = Join-Path $root '.tooling/style-baseline'
        $before = @{}
        foreach($file in Get-ChildItem -LiteralPath $baseline -Recurse -File) {
            $before[$file.FullName.Substring($baseline.Length)] = [System.IO.File]::ReadAllBytes($file.FullName)
        }
        $changes = @(Invoke-Lint $root @{ UpdateBaseline = $true } | Where-Object { $_.Added -or $_.Removed })
        if($changes.Count -gt 0) {
            return "changed: $(($changes | ForEach-Object { "$($_.Page) +$($_.Added) -$($_.Removed)" }) -join '; ')"
        }
        $after = @(Get-ChildItem -LiteralPath $baseline -Recurse -File)
        if($after.Count -ne $before.Count) {
            return "expected $($before.Count) baseline files, found $($after.Count)"
        }
        foreach($file in $after) {
            $name = $file.FullName.Substring($baseline.Length)
            if(-not $before.ContainsKey($name) -or [System.Convert]::ToBase64String($before[$name]) -cne [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file.FullName))) {
                return "rewrote $name"
            }
        }
    }

    Test-Case 'ratchet: adding one long sentence to a page fails' {
        $root = Copy-Fixture 'ratchet'
        $text = Read-Page $root 'README.md'
        $text = $text.Replace("## See also`n", "$otherLongSentence`n`n## See also`n")
        Write-Page $root 'README.md' $text
        $results = @(Invoke-Lint $root)
        foreach($result in $results) {
            Write-Host "      $($result.Text)"
        }
        Compare-Location $results @("README.md:$(Get-LineNumber $text $otherLongSentence): sentence-length")
    }

    Test-Case 'ratchet: a heading after See also fails' {
        $root = Copy-Fixture 'ratchet'
        $text = (Read-Page $root 'README.md') + "`n## Details`n`nA section after See also.`n"
        Write-Page $root 'README.md' $text
        $results = @(Invoke-Lint $root)
        foreach($result in $results) {
            Write-Host "      $($result.Text)"
        }
        Compare-Location $results @("README.md:$(Get-LineNumber $text '## Details'): see-also-last")
    }

    Test-Case 'ratchet: a subheading inside See also fails' {
        $root = Copy-Fixture 'ratchet'
        $text = (Read-Page $root 'README.md') + "`n### More links`n`n- [Ratchet fixture](README.md)`n"
        Write-Page $root 'README.md' $text
        Compare-Location @(Invoke-Lint $root) @("README.md:$(Get-LineNumber $text '### More links'): see-also-links")
    }

    Test-Case 'ratchet: editing above a baselined violation keeps it baselined' {
        $root = Copy-Fixture 'ratchet'
        $text = Read-Page $root 'README.md'
        $text = $text.Replace("# Ratchet fixture`n", "# Ratchet fixture`n`nA new first paragraph.`n`nA second one moves every line below it.`n")
        Write-Page $root 'README.md' $text
        Compare-Location @(Invoke-Lint $root) @()
    }

    Test-Case 'ratchet: an edited violation is new' {
        $root = Copy-Fixture 'ratchet'
        $text = (Read-Page $root 'README.md').Replace('before the end arrives here.', 'before the end arrives there.')
        Write-Page $root 'README.md' $text
        Compare-Location @(Invoke-Lint $root) @("README.md:5: sentence-length")
    }

    Test-Case 'ratchet: a fixed violation passes, and -Prune drops only its entry' {
        $root = Copy-Fixture 'ratchet'
        Write-Page $root 'README.md' ((Read-Page $root 'README.md').Replace($longSentence, 'A short sentence.'))
        $problem = Compare-Location @(Invoke-Lint $root) @()
        if($problem) {
            return $problem
        }
        $changes = @(Invoke-Lint $root @{ Prune = $true } | Where-Object { $_.Added -or $_.Removed })
        $summary = ($changes | ForEach-Object { "$($_.Page) +$($_.Added) -$($_.Removed)" }) -join '; '
        if($summary -cne 'README.md +0 -1') {
            return "-Prune changed: $summary"
        }
        Compare-Location @(Invoke-Lint $root) @()
    }

    Test-Case 'ratchet: a violation moved to another page stays baselined, and -Prune moves its entry' {
        $root = Copy-Fixture 'ratchet'
        Write-Page $root 'README.md' ((Read-Page $root 'README.md').Replace("$longSentence`n`n", ''))
        Write-Page $root 'Clients/Go/README.md' ((Read-Page $root 'Clients/Go/README.md') + "`n$longSentence`n")
        $problem = Compare-Location @(Invoke-Lint $root) @()
        if($problem) {
            return $problem
        }
        $changes = @(Invoke-Lint $root @{ Prune = $true } | Where-Object { $_.Added -or $_.Removed })
        $summary = ($changes | ForEach-Object { "$($_.Page) +$($_.Added) ($($_.MovedIn) moved in) -$($_.Removed)" }) -join '; '
        if($summary -cne 'Clients/Go/README.md +1 (1 moved in) -0; README.md +0 (0 moved in) -1') {
            return "-Prune changed: $summary"
        }
        Compare-Location @(Invoke-Lint $root) @()
    }

    Test-Case 'ratchet: -UpdateBaseline accepts a new violation' {
        $root = Copy-Fixture 'ratchet'
        Write-Page $root 'README.md' ((Read-Page $root 'README.md').Replace("## See also`n", "$otherLongSentence`n`n## See also`n"))
        $changes = @(Invoke-Lint $root @{ UpdateBaseline = $true } | Where-Object { $_.Added -or $_.Removed })
        $summary = ($changes | ForEach-Object { "$($_.Page) +$($_.Added) ($($_.MovedIn) moved in) -$($_.Removed)" }) -join '; '
        if($summary -cne 'README.md +1 (0 moved in) -0') {
            return "-UpdateBaseline changed: $summary"
        }
        Compare-Location @(Invoke-Lint $root) @()
    }

    Test-Case 'ratchet: -RequireZero structural fails a baselined structural violation' {
        Compare-Location @(Invoke-Lint (Join-Path $fixtures 'ratchet') @{ RequireZero = @('structural') }) @('README.md:9: mql-fence', 'README.md:14: shell-flag-line')
    }

    Test-Case 'ratchet: -RequireZeroFor limits a required rule to the pages it names' {
        $options = @{ RequireZero = @('code-width'); RequireZeroFor = @('Clients/*/README.md') }
        Compare-Location @(Invoke-Lint (Join-Path $fixtures 'ratchet') $options) @('Clients/Go/README.md:6: code-width')
    }

    Test-Case 'ratchet: a generated fence over 100 characters passes, and the same fence untagged fails' {
        $root = Copy-Fixture 'ratchet'
        $page = (Read-Page $root 'Clients/Go/README.md') + "`n" + '```go title="shop_gen.go" generated' + "`n// $wideLine`n" + '```' + "`n"
        Write-Page $root 'Clients/Go/README.md' $page
        $problem = Compare-Location @(Invoke-Lint $root) @()
        if($problem) {
            return "generated: $problem"
        }
        $page = $page.Replace('```go title="shop_gen.go" generated', '```go title="shop_gen.go"')
        Write-Page $root 'Clients/Go/README.md' $page
        Compare-Location @(Invoke-Lint $root) @("Clients/Go/README.md:$(Get-LineNumber $page "// $wideLine"): code-width")
    }

    Test-Case 'ratchet: a manual with no baseline fails with one line' {
        $root = Copy-Fixture 'ratchet'
        Remove-Item -LiteralPath (Join-Path $root '.tooling/style-baseline') -Recurse -Force
        $results = @(Invoke-Lint $root)
        if($results.Count -ne 1 -or $results[0].Rule -cne 'baseline') {
            return "expected one baseline failure, got: $(($results | ForEach-Object { $_.Text }) -join '; ')"
        }
        Write-Host "      $($results[0].Text)"
    }

    # A key holds a violation's letters as written: a case mapping follows the host's Unicode tables,
    # which differ between Windows and Linux, so a key that mapped case would differ between them.
    # The script stays ASCII, which Windows PowerShell reads without a byte order mark, so it spells the
    # accented capital by its code point.
    Test-Case 'ratchet: a violation edited only in the case of its letters is new' {
        $root = Copy-Fixture 'ratchet'
        $capitalE = [string][char]0x00C9
        $before = "Keys keep each letter as it is written, so this sentence about the ${capitalE}cole"
        $after = "KEYS keep each letter as it is written, so this sentence about the ${capitalE}COLE"
        $text = Read-Page $root 'README.md'
        if(-not $text.Contains($before)) {
            return "the ratchet fixture has no sentence that opens '$before'"
        }
        $text = $text.Replace($before, $after)
        Write-Page $root 'README.md' $text
        $line = @($text.Split("`n") | Where-Object { $_.StartsWith($after) })[0]
        Compare-Location @(Invoke-Lint $root) @("README.md:$(Get-LineNumber $text $line): sentence-length")
    }

    # A violation whose key holds no text of the page's own (a missing client link, an empty alert, a
    # retired or misplaced heading) stays with its page, so an entry another page no longer uses cannot
    # cover it.
    $clientPages = [ordered]@{
        'Clients/Go/README.md' = "# Go client`n`nThe Go client sends MQL to a server.`n"
        'Clients/Go/queries.md' = "# Queries`n`nRead rows with a query.`n"
        'Clients/Go/transactions.md' = "# Transactions`n`nRun writes as one.`n"
        'Clients/PHP/README.md' = "# PHP client`n`nThe PHP client sends MQL to a server.`n"
        'Clients/PHP/queries.md' = "# Queries`n`nRead rows with a query.`n"
        'Clients/PHP/transactions.md' = "# Transactions`n`nRun writes as one.`n"
        'MqlReference/queries.md' = "# Queries`n`nRead rows with FROM.`n`nEach client's way: [Go](../Clients/Go/queries.md).`n"
        'MqlReference/transactions.md' = "# Transactions`n`nRun writes as one.`n`nEach client's way: [Go](../Clients/Go/transactions.md) and [PHP](../Clients/PHP/transactions.md).`n"
    }
    Test-Case 'ratchet: a client link added on one page does not cover one removed from another' {
        $root = New-Tree $clientPages
        [void](Invoke-Lint $root @{ UpdateBaseline = $true })
        Write-Page $root 'MqlReference/queries.md' "# Queries`n`nRead rows with FROM.`n`nEach client's way: [Go](../Clients/Go/queries.md) and [PHP](../Clients/PHP/queries.md).`n"
        Write-Page $root 'MqlReference/transactions.md' "# Transactions`n`nRun writes as one.`n`nEach client's way: [Go](../Clients/Go/transactions.md).`n"
        Compare-Location @(Invoke-Lint $root) @('MqlReference/transactions.md:1: client-links')
    }

    Test-Case 'ratchet: an alert given its body on one page does not cover an empty one on another' {
        $root = New-Tree ([ordered]@{
            'README.md' = "# Alerts`n`nA page with an empty alert.`n`n> [!NOTE]`n`nText after it.`n"
            'other.md' = "# Other`n`nAnother page.`n"
        })
        [void](Invoke-Lint $root @{ UpdateBaseline = $true })
        Write-Page $root 'README.md' "# Alerts`n`nA page with an alert.`n`n> [!NOTE]`n> Its body.`n`nText after it.`n"
        Write-Page $root 'other.md' "# Other`n`nAnother page.`n`n> [!NOTE]`n`nText after it.`n"
        Compare-Location @(Invoke-Lint $root) @('other.md:5: alert-kind')
    }

    Test-Case 'ratchet: a heading retired on one page does not cover one added to another' {
        $root = New-Tree ([ordered]@{
            'README.md' = "# Retired`n`nA page with a retired section.`n`n## Usage pitfalls`n`n- A mistake.`n"
            'other.md' = "# Other`n`nAnother page.`n"
        })
        [void](Invoke-Lint $root @{ UpdateBaseline = $true })
        Write-Page $root 'README.md' "# Retired`n`nA page with a retired section.`n`n## Common mistakes`n`n- A mistake.`n"
        Write-Page $root 'other.md' "# Other`n`nAnother page.`n`n## Usage pitfalls`n`n- A mistake.`n"
        Compare-Location @(Invoke-Lint $root) @('other.md:5: retired-section')
    }

    # PowerShell's location is not the process's current directory, and a relative path given to the lint
    # names a place from the location, as every PowerShell command reads it.
    Test-Case 'a relative -Root and -BaselineDirectory resolve against the current location' {
        $processDirectory = [System.Environment]::CurrentDirectory
        Push-Location -LiteralPath $fixtures
        try {
            [System.Environment]::CurrentDirectory = [System.IO.Path]::GetTempPath()
            $results = @(& $lint -Root 'ratchet' -BaselineDirectory 'ratchet/.tooling/style-baseline' -PassThru)
            if($results.Count -gt 0) {
                return "reported: $(($results | ForEach-Object { $_.Text }) -join '; ')"
            }
        } finally {
            [System.Environment]::CurrentDirectory = $processDirectory
            Pop-Location
        }
    }
} finally {
    foreach($copy in $copies) {
        if(Test-Path -LiteralPath $copy) {
            Remove-Item -LiteralPath $copy -Recurse -Force
        }
    }
}

if($failures.Count -gt 0) {
    Write-Host ''
    $cases = if($failures.Count -eq 1) { '1 case' } else { "$($failures.Count) cases" }
    Write-Host "Style lint fixtures: $cases failed."
    exit 1
}
Write-Host ''
Write-Host 'Style lint fixtures passed.'
