<#
.SYNOPSIS
    Holds the manual to the house style of .tooling/STYLE.md.

.DESCRIPTION
    Reads every Markdown page under -Root whose path has no part that starts with a dot, which is every page
    the site publishes, and checks it against the rules that STYLE.md's "The style lint" section lists. A
    failure prints as path:line: rule: message.

    Every rule ratchets per page. A page's baseline, .tooling/style-baseline/<page>.txt, lists the
    violations the page held when it was baselined. Each entry names a violation by its rule and a hash of
    its text, never by its line, so an edit elsewhere on the page keeps the entry, a violation moved to
    another page takes its entry along, and an edit to the violating sentence, paragraph or line itself
    makes the violation new. A violation whose key holds no text of the page's own (a missing client
    link, an empty alert, a retired or misplaced heading) stays with its page. A violation that no entry
    covers fails.

    -UpdateBaseline writes every page's baseline from the page as it is. -Prune drops the entries of
    violations that are gone, moves the entries of moved ones, and adds none. -RequireZero fails every
    violation of the rules it names, baselined or not, on every page or only on the pages -RequireZeroFor
    names.

.PARAMETER Root
    The manual's root. By default the directory that holds the .tooling folder this script is in. A
    relative path, here and in -BaselineDirectory, names a place from PowerShell's current location.

.PARAMETER Path
    Pages to report on or rewrite the baselines of, as paths relative to -Root, with * and ? wildcards.
    Every page is still read, so a violation moved from another page is recognized. By default every page.

.PARAMETER BaselineDirectory
    Where the baselines are. By default <Root>/.tooling/style-baseline.

.PARAMETER UpdateBaseline
    Writes each page's baseline from its current violations, accepting new ones, instead of checking.

.PARAMETER Prune
    Rewrites each page's baseline without the violations that are gone, with the moved ones where they
    went, and with no new one, instead of checking.

.PARAMETER RequireZero
    Rules every violation of which fails, baselined or not: rule names, 'structural' for every structural
    rule, or 'all'.

.PARAMETER RequireZeroFor
    Limits -RequireZero to these pages, as paths relative to -Root with * and ? wildcards.

.PARAMETER IncludeBaselined
    Also lists the violations that pass because a baseline entry covers them.

.PARAMETER PassThru
    Returns the failures, or in -UpdateBaseline and -Prune the changed baselines, as objects, and neither
    prints nor exits. Mnemic's Scripts/lint-documentation.ps1 runs the lint this way.

.PARAMETER ListRules
    Lists the rules and exits.
#>
[CmdletBinding()]
param(
    [string] $Root,
    [string[]] $Path,
    [string] $BaselineDirectory,
    [switch] $UpdateBaseline,
    [switch] $Prune,
    [string[]] $RequireZero,
    [string[]] $RequireZeroFor,
    [switch] $IncludeBaselined,
    [switch] $PassThru,
    [switch] $ListRules
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Each rule: whether it is structural (one that -RequireZero structural demands zero of on every page),
# the STYLE.md rule or anatomy that states it, and what it holds.
$rules = [ordered]@{
    'see-also-last'    = @{ Structural = $true; Source = 'rule 23'; Summary = '## See also is the last section of a page.' }
    'see-also-links'   = @{ Structural = $true; Source = 'rule 23'; Summary = 'See also holds only list items that open with a link.' }
    'retired-section'  = @{ Structural = $true; Source = 'rule 2 and the MQL statement reference page anatomy'; Summary = "No 'Detailed syntax and execution' or 'Usage pitfalls' section and no 'In this section' summary." }
    'mql-fence'        = @{ Structural = $true; Source = 'rule 20'; Summary = 'An MQL statement is tagged sql, never mql.' }
    'alert-kind'       = @{ Structural = $true; Source = 'rule 21'; Summary = 'A notice is a GitHub alert of one of the five kinds, its marker alone on its line.' }
    'alert-adjacent'   = @{ Structural = $true; Source = 'rule 21'; Summary = 'Two notices never stand in a row.' }
    'client-links'     = @{ Structural = $true; Source = 'the MQL statement reference page anatomy'; Summary = "The MQL pages queries, transactions, subscriptions, cancellation and temporal link every client's page on their topic." }
    'tls-pin'          = @{ Structural = $true; Source = 'rule 27'; Summary = "The server's certificate is named by its fingerprint, never a pin, in prose, tables, headings or code." }
    'see-also-missing' = @{ Structural = $true; Source = 'rule 23 and the client guide topic page anatomy'; Summary = "A client topic page ends with ## See also." }
    'opening-sentence' = @{ Structural = $true; Source = 'rule 2'; Summary = 'A page opens, below its title, with one sentence of 25 words or fewer, outside Protocol/ and release-notes/.' }
    'semicolon'        = @{ Structural = $true; Source = 'rule 7'; Summary = 'No semicolon joins two clauses in prose or a table cell.' }
    'cell-length'      = @{ Structural = $true; Source = 'rule 5'; Summary = 'A sentence in a table cell has at most 40 words in a guide and 60 in the reference and the specifications.' }
    'edition-marker'   = @{ Structural = $true; Source = 'rule 28'; Summary = 'What needs Mnemic Enterprise is marked once, in the exact form: under its heading, or in its row or item.' }
    'mql-clause-line'  = @{ Structural = $true; Source = 'rule 19'; Summary = "MQL inside client code holds one clause a line, on a page in Clients/ or Clustering/ or at the manual's root." }
    'shell-flag-line'  = @{ Structural = $true; Source = 'rule 19'; Summary = "A shell command holds one flag a line, on a page in Clients/ or Clustering/ or at the manual's root." }
    'sentence-length'  = @{ Structural = $false; Source = 'rule 5'; Summary = 'A sentence has at most 40 words in a guide and 60 in the reference and the specifications.' }
    'paragraph-length' = @{ Structural = $false; Source = 'rule 6'; Summary = 'A paragraph has at most 120 words in a guide and 200 in the reference and the specifications.' }
    'code-width'       = @{ Structural = $false; Source = 'rule 19'; Summary = "A code line on a page in Clients/ or Clustering/ or at the manual's root has at most 100 characters, unless its fence carries 'generated'." }
    'banned-phrase'    = @{ Structural = $false; Source = 'rules 10, 26 and 28'; Summary = 'No filler words, no history wording and no other name for an edition.' }
}

if($ListRules) {
    foreach($name in $rules.Keys) {
        $rule = $rules[$name]
        $kind = if($rule.Structural) { 'structural' } else { 'ratchet' }
        Write-Host ('{0,-17} {1,-10} {2} ({3})' -f $name, $kind, $rule.Summary, $rule.Source)
    }
    return
}

if($UpdateBaseline -and $Prune) {
    throw '-UpdateBaseline and -Prune are alternatives: -UpdateBaseline accepts new violations, -Prune never does.'
}

# A relative path names a place from PowerShell's location, as every PowerShell command reads it. The
# process's current directory, which .NET resolves against, is not that location in a session that has
# changed it.
function Resolve-FullPath {
    param([string] $Value)

    [System.IO.Path]::GetFullPath($PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Value)).TrimEnd('\', '/')
}

if([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
$Root = Resolve-FullPath $Root
if(-not [System.IO.Directory]::Exists($Root)) {
    throw "The manual's root '$Root' does not exist."
}
if([string]::IsNullOrWhiteSpace($BaselineDirectory)) {
    $BaselineDirectory = [System.IO.Path]::Combine($Root, '.tooling', 'style-baseline')
}
$BaselineDirectory = Resolve-FullPath $BaselineDirectory

# A list parameter may arrive as one comma-separated string from pwsh -File.
function Split-ListParameter {
    param([string[]] $Values)

    $items = [System.Collections.Generic.List[string]]::new()
    if($null -ne $Values) {
        foreach($value in $Values) {
            foreach($part in ($value -split ',')) {
                $item = $part.Trim().Replace('\', '/')
                if($item.Length -gt 0) {
                    $items.Add($item)
                }
            }
        }
    }
    , $items.ToArray()
}

$scopePatterns = Split-ListParameter $Path
$zeroPatterns = Split-ListParameter $RequireZeroFor
$zeroRules = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
foreach($value in (Split-ListParameter $RequireZero)) {
    if($value -ceq 'all' -or $value -ceq 'structural') {
        foreach($name in $rules.Keys) {
            if($value -ceq 'all' -or $rules[$name].Structural) {
                [void]$zeroRules.Add($name)
            }
        }
    } elseif($rules.Contains($value)) {
        [void]$zeroRules.Add($value)
    } else {
        throw "-RequireZero names no rule '$value'; -ListRules lists them."
    }
}

function Test-PathMatch {
    param([string] $Page, [string[]] $Patterns)

    foreach($pattern in $Patterns) {
        if($Page -like $pattern) {
            return $true
        }
    }
    $false
}

function Test-InScope {
    param([string] $Page)

    $scopePatterns.Length -eq 0 -or (Test-PathMatch $Page $scopePatterns)
}

function Test-RequireZero {
    param([string] $Rule, [string] $Page)

    $zeroRules.Contains($Rule) -and ($zeroPatterns.Length -eq 0 -or (Test-PathMatch $Page $zeroPatterns))
}

# ---------------------------------------------------------------------------------------------------
# Pages

function Get-PagePath {
    param([string] $Directory, [string] $Prefix)

    $files = [System.IO.Directory]::GetFiles($Directory)
    [System.Array]::Sort($files, [System.StringComparer]::Ordinal)
    foreach($file in $files) {
        $name = [System.IO.Path]::GetFileName($file)
        if(-not $name.StartsWith('.') -and $name.EndsWith('.md', [System.StringComparison]::Ordinal)) {
            $Prefix + $name
        }
    }
    $directories = [System.IO.Directory]::GetDirectories($Directory)
    [System.Array]::Sort($directories, [System.StringComparer]::Ordinal)
    foreach($subdirectory in $directories) {
        $name = [System.IO.Path]::GetFileName($subdirectory)
        if(-not $name.StartsWith('.') -and $name -cne 'node_modules') {
            Get-PagePath $subdirectory ($Prefix + $name + '/')
        }
    }
}

# Protocol/ and the client conventions are specifications, MqlReference/ is the reference, and every
# other page is a guide.
function Get-PageClass {
    param([string] $Page)

    if($Page.StartsWith('Protocol/', [System.StringComparison]::Ordinal) -or $Page -ceq 'Clients/conventions.md') {
        return 'specification'
    }
    if($Page.StartsWith('MqlReference/', [System.StringComparison]::Ordinal)) {
        return 'reference'
    }
    'guide'
}

# A leading YAML front-matter block is metadata, not prose. Returns the index of the first line after it, or 0.
function Get-FrontMatterEnd {
    param([string[]] $Lines)

    if($Lines.Length -eq 0 -or $Lines[0] -cne '---') {
        return 0
    }
    for($index = 1; $index -lt $Lines.Length; $index++) {
        if($Lines[$index] -ceq '---') {
            return $index + 1
        }
    }
    0
}

# ---------------------------------------------------------------------------------------------------
# Blocks: the page cut into headings, prose, blockquotes, tables, code blocks, HTML lines and link
# definitions. Prose is never hard-wrapped (mnemic's lint holds that), but a paragraph that continues on
# the next line is read as one paragraph all the same.

$fenceOpen = [regex]::new('^(\s*)(`{3,}|~{3,})(.*)$')
$fenceClose = [regex]::new('^\s*(`{3,}|~{3,})\s*$')
$headingLine = [regex]::new('^\s{0,3}(#{1,6})(?:\s+(.*?))?\s*$')
$quoteLine = [regex]::new('^\s{0,3}>')
$quotePrefix = [regex]::new('^\s{0,3}>\s?')
$listItemLine = [regex]::new('^(\s*)([-*+]|\d{1,9}[.)])(?:\s+(.*))?$')
$thematicBreak = [regex]::new('^\s{0,3}([-*_])(\s*\1){2,}\s*$')
$setextUnderline = [regex]::new('^\s{0,3}(=+|-+)\s*$')
$htmlLine = [regex]::new('^\s{0,3}<(/?[A-Za-z][A-Za-z0-9-]*[\s/>]|!--|\?|!\[CDATA\[|![A-Za-z])')
$linkDefinition = [regex]::new('^\s{0,3}\[[^\]]+\]:\s*<?([^\s>]+)')
$tableDelimiter = [regex]::new('^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$')
$indentedCode = [regex]::new('^( {4,}|\t)')

function Remove-Indent {
    param([string] $Line, [int] $Width)

    $index = 0
    while($index -lt $Width -and $index -lt $Line.Length -and $Line[$index] -eq ' ') {
        $index++
    }
    $Line.Substring($index)
}

function Read-Block {
    param([string[]] $Lines)

    $blocks = [System.Collections.Generic.List[object]]::new()
    $count = $Lines.Length
    $index = Get-FrontMatterEnd $Lines
    $open = $null
    $quote = $null
    $quoteParagraph = $null
    $inList = $false
    $previousBlank = $true
    while($index -lt $count) {
        $line = $Lines[$index]
        $number = $index + 1

        if($line.Trim().Length -eq 0) {
            $open = $null
            $quote = $null
            $quoteParagraph = $null
            $previousBlank = $true
            $index++
            continue
        }

        # Each block kind opens with its own character, which decides the patterns worth running.
        $lead = $line.TrimStart()
        $first = $lead[0]
        if($first -eq '>' -and $quoteLine.IsMatch($line)) {
            $inner = $quotePrefix.Replace($line, '', 1)
            while($quoteLine.IsMatch($inner)) {
                $inner = $quotePrefix.Replace($inner, '', 1)
            }
            if($null -eq $quote) {
                $quote = @{ Type = 'quote'; Line = $number; Paragraphs = [System.Collections.Generic.List[object]]::new() }
                $blocks.Add($quote)
                $open = $null
            }
            $fence = $fenceOpen.Match($inner)
            if($inner.Trim().Length -eq 0) {
                $quoteParagraph = $null
            } elseif($fence.Success -and -not ($fence.Groups[2].Value[0] -eq '`' -and $fence.Groups[3].Value.Contains('`'))) {
                $marker = $fence.Groups[2].Value
                $block = @{ Type = 'fence'; Line = $number; Info = $fence.Groups[3].Value.Trim(); Content = [System.Collections.Generic.List[string]]::new(); ContentLines = [System.Collections.Generic.List[int]]::new() }
                $index++
                $closed = $false
                while($index -lt $count -and $quoteLine.IsMatch($Lines[$index])) {
                    $content = $quotePrefix.Replace($Lines[$index], '', 1)
                    $close = $fenceClose.Match($content)
                    if($close.Success -and $close.Groups[1].Value[0] -eq $marker[0] -and $close.Groups[1].Value.Length -ge $marker.Length) {
                        $closed = $true
                        break
                    }
                    $block.Content.Add($content)
                    $block.ContentLines.Add($index + 1)
                    $index++
                }
                $blocks.Add($block)
                $quoteParagraph = $null
                # A code block the quote ends before its closing fence leaves the next line unread.
                if(-not $closed) {
                    $previousBlank = $false
                    continue
                }
            } else {
                if($null -eq $quoteParagraph) {
                    $quoteParagraph = [System.Collections.Generic.List[object]]::new()
                    $quote.Paragraphs.Add($quoteParagraph)
                }
                $quoteParagraph.Add(@{ Text = $inner; Line = $number })
            }
            $previousBlank = $false
            $index++
            continue
        }
        $quote = $null
        $quoteParagraph = $null

        $fence = if($first -eq '`' -or $first -eq '~') { $fenceOpen.Match($line) } else { $null }
        if($null -ne $fence -and $fence.Success -and -not ($fence.Groups[2].Value[0] -eq '`' -and $fence.Groups[3].Value.Contains('`'))) {
            $indent = $fence.Groups[1].Value.Length
            $marker = $fence.Groups[2].Value
            $block = @{ Type = 'fence'; Line = $number; Info = $fence.Groups[3].Value.Trim(); Content = [System.Collections.Generic.List[string]]::new(); ContentLines = [System.Collections.Generic.List[int]]::new() }
            $index++
            while($index -lt $count) {
                $close = $fenceClose.Match($Lines[$index])
                if($close.Success -and $close.Groups[1].Value[0] -eq $marker[0] -and $close.Groups[1].Value.Length -ge $marker.Length) {
                    break
                }
                if($indent -eq 0) {
                    $block.Content.Add($Lines[$index])
                } else {
                    $block.Content.Add((Remove-Indent $Lines[$index] $indent))
                }
                $block.ContentLines.Add($index + 1)
                $index++
            }
            $blocks.Add($block)
            if($indent -eq 0) {
                $inList = $false
            }
            $open = $null
            $previousBlank = $false
            $index++
            continue
        }

        if($previousBlank -and -not $inList -and $null -eq $open -and $indentedCode.IsMatch($line)) {
            $block = @{ Type = 'fence'; Line = $number; Info = ''; Content = [System.Collections.Generic.List[string]]::new(); ContentLines = [System.Collections.Generic.List[int]]::new() }
            while($index -lt $count -and ($Lines[$index].Trim().Length -eq 0 -or $indentedCode.IsMatch($Lines[$index]))) {
                if($Lines[$index].Trim().Length -gt 0) {
                    $block.Content.Add((Remove-Indent $Lines[$index].Replace("`t", '    ') 4))
                    $block.ContentLines.Add($index + 1)
                }
                $index++
            }
            $blocks.Add($block)
            $previousBlank = $true
            continue
        }

        $heading = if($first -eq '#') { $headingLine.Match($line) } else { $null }
        if($null -ne $heading -and $heading.Success) {
            $text = [regex]::Replace($heading.Groups[2].Value, '\s+#+\s*$', '')
            $blocks.Add(@{ Type = 'heading'; Line = $number; Level = $heading.Groups[1].Value.Length; Text = $text })
            if(-not $line.StartsWith(' ')) {
                $inList = $false
            }
            $open = $null
            $previousBlank = $false
            $index++
            continue
        }

        if($line.Contains('|')) {
            $next = if($index + 1 -lt $count) { $Lines[$index + 1] } else { '' }
            if($line.TrimStart().StartsWith('|') -or ($next.Contains('-') -and $tableDelimiter.IsMatch($next))) {
                $block = @{ Type = 'table'; Line = $number; Rows = [System.Collections.Generic.List[object]]::new() }
                while($index -lt $count -and $Lines[$index].Trim().Length -gt 0 -and $Lines[$index].Contains('|')) {
                    if(-not $tableDelimiter.IsMatch($Lines[$index])) {
                        $block.Rows.Add(@{ Text = $Lines[$index]; Line = $index + 1 })
                    }
                    $index++
                }
                $blocks.Add($block)
                $open = $null
                $previousBlank = $false
                continue
            }
        }

        if($first -eq '<' -and $htmlLine.IsMatch($line)) {
            $blocks.Add(@{ Type = 'html'; Line = $number })
            if($line.TrimStart().StartsWith('<!--') -and -not $line.Contains('-->')) {
                while($index + 1 -lt $count -and -not $Lines[$index].Contains('-->')) {
                    $index++
                }
            }
            $open = $null
            $previousBlank = $false
            $index++
            continue
        }

        $definition = if($first -eq '[') { $linkDefinition.Match($line) } else { $null }
        if($null -ne $definition -and $definition.Success) {
            $blocks.Add(@{ Type = 'linkdef'; Line = $number; Target = $definition.Groups[1].Value })
            $open = $null
            $previousBlank = $false
            $index++
            continue
        }

        $breakCandidate = $first -eq '-' -or $first -eq '*' -or $first -eq '_' -or $first -eq '='
        if($breakCandidate -and ($thematicBreak.IsMatch($line) -or ($null -ne $open -and $setextUnderline.IsMatch($line)))) {
            $open = $null
            $previousBlank = $false
            $index++
            continue
        }

        $item = if($first -eq '-' -or $first -eq '*' -or $first -eq '+' -or [char]::IsDigit($first)) { $listItemLine.Match($line) } else { $null }
        if($null -ne $item -and $item.Success) {
            $open = @{ Type = 'prose'; Kind = 'item'; Line = $number; Segments = [System.Collections.Generic.List[object]]::new() }
            $open.Segments.Add(@{ Text = $item.Groups[3].Value; Line = $number })
            $blocks.Add($open)
            $inList = $true
        } elseif($null -ne $open -and -not $previousBlank) {
            $open.Segments.Add(@{ Text = $line.Trim(); Line = $number })
        } else {
            if(-not ($line.StartsWith(' ') -or $line.StartsWith("`t"))) {
                $inList = $false
            }
            $open = @{ Type = 'prose'; Kind = 'paragraph'; Line = $number; Segments = [System.Collections.Generic.List[object]]::new() }
            $open.Segments.Add(@{ Text = $line.Trim(); Line = $number })
            $blocks.Add($open)
        }
        $previousBlank = $false
        $index++
    }
    , $blocks
}

# ---------------------------------------------------------------------------------------------------
# Inline text: code spans become placeholders that never end a sentence and count by their own words;
# links read as their text; emphasis, escapes and inline HTML disappear.

$codeSpan = [regex]::new('(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)')
$placeholder = [regex]::new([string][char]1 + '(\d+)' + [string][char]2)
$image = [regex]::new('!\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)')
$inlineLink = [regex]::new('\[((?:[^\[\]]|\[[^\[\]]*\])*)\]\((?:[^()]|\([^()]*\))*\)')
$referenceLink = [regex]::new('\[((?:[^\[\]]|\[[^\[\]]*\])*)\]\[[^\]]*\]')
$autoLink = [regex]::new('<((?:https?|mailto|ftp):[^>\s]*)>')
$inlineHtml = [regex]::new('</?(?:a|abbr|b|br|code|del|details|div|em|i|img|ins|kbd|p|small|span|strong|sub|summary|sup|u)\b[^>]*>', 'IgnoreCase')
$escape = [regex]::new('\\([!-/:-@\[-`{-~])')
$emphasis = [regex]::new('\*+|(?<![\p{L}\p{N}])_+|_+(?![\p{L}\p{N}])')
$linkTarget = [regex]::new('\]\(\s*<?([^)\s>]+)')
$word = [regex]::new('\S*[\p{L}\p{N}]\S*')
$codeWord = [regex]::new('\S+')
$whitespace = [regex]::new('\s+')
# A key keeps its text's letters as they are: a case mapping follows the host's Unicode tables, which
# differ between Windows and Linux, so a key written on one would not match on the other. Only white
# space folds, by a class spelled out here for the same reason.
$keySpace = [regex]::new('[\t\n\v\f\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]+')
# A sentence ends at ., ! or ? (and any closing quote, bracket or emphasis) before white space and a
# word that opens with a capital, a digit or a code span; e.g., i.e., vs., cf., approx. and incl. never end one.
$sentenceBreak = [regex]::new('(?<=[.!?][)\]"''' + [string][char]0x201D + [string][char]0x2019 + '*_]*)(?<!(?:^|[\s(\[])(?:e\.g|i\.e|vs|cf|approx|incl)\.[)\]"''' + [string][char]0x201D + [string][char]0x2019 + '*_]*)\s+(?=[(\["''' + [string][char]0x201C + [string][char]0x2018 + '*_]*[\p{Lu}\p{N}' + [string][char]1 + '])')

# Masks one prose text. Returns the masked text and the code spans' contents, indexed by placeholder.
function ConvertTo-Masked {
    param([string] $Text, [System.Collections.Generic.List[string]] $Code)

    $masked = $Text
    if($Text.IndexOf('`') -ge 0) {
        $builder = [System.Text.StringBuilder]::new()
        $last = 0
        foreach($match in $codeSpan.Matches($Text)) {
            [void]$builder.Append($Text, $last, $match.Index - $last)
            [void]$builder.Append([char]1).Append($Code.Count).Append([char]2)
            $Code.Add($match.Groups[2].Value.Trim())
            $last = $match.Index + $match.Length
        }
        [void]$builder.Append($Text, $last, $Text.Length - $last)
        $masked = $builder.ToString()
    }
    if($masked.IndexOf('[') -ge 0) {
        $masked = $image.Replace($masked, '$1')
        $masked = $inlineLink.Replace($masked, '$1')
        $masked = $referenceLink.Replace($masked, '$1')
    }
    if($masked.IndexOf('<') -ge 0) {
        $masked = $autoLink.Replace($masked, '$1')
        $masked = $inlineHtml.Replace($masked, ' ')
    }
    if($masked.IndexOf([char]92) -ge 0) {
        $masked = $escape.Replace($masked, '$1')
    }
    if($masked.IndexOf('*') -ge 0 -or $masked.IndexOf('_') -ge 0) {
        $masked = $emphasis.Replace($masked, '')
    }
    $masked
}

# Puts each code span back: as its text (for a key or for context), or as `code` (for phrase checks).
function Expand-Code {
    param([string] $Masked, [System.Collections.Generic.List[string]] $Code, [string] $Mode)

    if($Masked.IndexOf([char]1) -lt 0) {
        return $Masked
    }
    $builder = [System.Text.StringBuilder]::new()
    $last = 0
    foreach($match in $placeholder.Matches($Masked)) {
        [void]$builder.Append($Masked, $last, $match.Index - $last)
        $content = $Code[[int]$match.Groups[1].Value]
        if($Mode -ceq 'phrase') {
            [void]$builder.Append('`code`')
        } elseif($Mode -ceq 'display') {
            [void]$builder.Append('`').Append($content).Append('`')
        } else {
            [void]$builder.Append($content)
        }
        $last = $match.Index + $match.Length
    }
    [void]$builder.Append($Masked, $last, $Masked.Length - $last)
    $builder.ToString()
}

function Get-Key {
    param([string] $Text)

    $keySpace.Replace($Text.Trim(), ' ')
}

function Get-Excerpt {
    param([string] $Text)

    $words = $whitespace.Split($Text.Trim())
    $excerpt = ''
    foreach($part in $words) {
        $candidate = if($excerpt.Length -eq 0) { $part } else { "$excerpt $part" }
        if($candidate.Length -gt 72) {
            if($excerpt.Length -eq 0) {
                return $part.Substring(0, 72) + ' ...'
            }
            return "$excerpt ..."
        }
        $excerpt = $candidate
    }
    $excerpt
}

# ---------------------------------------------------------------------------------------------------
# Rules

$alertKinds = @('NOTE', 'TIP', 'IMPORTANT', 'WARNING', 'CAUTION')
$alertMarker = [regex]::new('^\s*\[!([A-Za-z]*)\]\s*(.*)$')
$inThisSection = [regex]::new('\bIn this section\b', 'IgnoreCase')
$detailedSyntax = [regex]::new('^Detailed syntax and execution\b', 'IgnoreCase')
$usagePitfalls = [regex]::new('^Usage pitfalls\b', 'IgnoreCase')
$seeAlsoHeading = [regex]::new('^See also$', 'IgnoreCase')
$opensWithLink = [regex]::new('^\s*(?:\[(?:[^\[\]]|\[[^\[\]]*\])*\](?:\(|\[)|<(?:https?|mailto):)')
$generatedFence = [regex]::new('(?:^|\s)generated(?:\s|$)')
$quotedValue = [regex]::new('"[^"]*"|''[^'']*''')
$clientTopics = @('queries', 'transactions', 'subscriptions', 'cancellation', 'temporal')
# Rule 7: a semicolon with more text after it in its unit joins clauses; an HTML entity's ';' is none.
$joiningSemicolon = [regex]::new(';(?=\s*\S)')
$entityEnd = [regex]::new('&(?:#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]*);$')
# Rule 2: a page's opening sentence has at most this many words.
$openingLimit = 25
# The client topic pages (rule 23 and the client guide topic page anatomy): every page of a client's
# folder but its README.
$clientTopicPage = [regex]::new('^Clients/[^/]+/(?!README\.md$)[^/]+\.md$')
# Rule 19 for code: the client languages, whose MQL strings hold one clause a line, and the shells, whose
# commands hold one flag a line.
$clientLanguages = @('csharp', 'cs', 'c#', 'ts', 'typescript', 'js', 'javascript', 'mjs', 'python', 'py', 'go', 'java', 'kotlin', 'kt', 'rust', 'rs', 'php')
$shellLanguages = @('bash', 'sh', 'shell', 'console', 'zsh', 'powershell', 'pwsh', 'ps1', 'ps')
$powerShellLanguages = @('powershell', 'pwsh', 'ps1', 'ps')
# An MQL clause keyword, in capitals, outside a bracketed name and not part of a longer word; a code line
# inside a multi-line string opens with one.
$mqlClausePattern = '(?:SELECT|FROM|WHERE|GROUP\s+BY|HAVING|ORDER\s+BY|LIMIT|OFFSET|SET|VALUES|RETURNING|ON\s+CONFLICT(?:\s+DO\s+(?:UPDATE\s+SET|NOTHING))?|INSERT\s+INTO|UPDATE|DELETE\s+FROM|(?:(?:LEFT|RIGHT|INNER|FULL|CROSS)\s+)?JOIN|UNION)(?![\w\]])'
$mqlClause = [regex]::new('(?<![\w\[@.$])' + $mqlClausePattern)
$mqlLineStart = [regex]::new('^\s*' + $mqlClausePattern)
$codeString = [regex]::new('"(?:[^"\\]|\\.)*"|''(?:[^''\\]|\\.)*''|`(?:[^`\\]|\\.)*`')
$bracketedName = [regex]::new('\[(?:[^\]]|\]\])*\]')
$mqlString = [regex]::new('''(?:[^'']|'''')*''')
$mqlStringCell = [regex]::new('^\s*''(?:[^'']|'''')*''\s*$')
$codeSpanCell = [regex]::new('^\s*`[^`]+`\s*$')
# Rule 28: the marker of what needs Mnemic Enterprise. A paragraph, item, quotation or cell that opens like
# one is held to the exact form. The capabilities are those a license names.
$editionCapabilities = @('cluster', 'follower-reads')
$editionMarkerStart = [regex]::new('^\s*[*_]*\s*Available\s+in\b[*_\s]*:', 'IgnoreCase')
$editionMarker = [regex]::new('^Available in: \*\*Mnemic Enterprise\*\*(?:, license capabilit(?:y (?<one>`[^`]+`)|ies (?<many>`[^`]+`(?:, `[^`]+`)* and `[^`]+`)))?\.$')
$editionBadge = [regex]::new('(\*\*|__)\s*Enterprise\s*\.?\s*\1', 'IgnoreCase')
$editionCell = [regex]::new('^\s*\S.* \*\*Enterprise\*\*\s*$')
# An item that opens with a link, and the badge after it. The dash is U+2014, which this ASCII script spells
# by its code point.
$openingLink = [regex]::new('^\s*\[(?:[^\[\]]|\[[^\[\]]*\])*\]\(\s*<?([^)\s>]+)')
$editionItem = [regex]::new('^\[(?:[^\[\]]|\[[^\[\]]*\])*\]\((?:[^()]|\([^()]*\))*\) ' + [string][char]0x2014 + ' \*\*Enterprise\.\*\* \S')
# The pages that hold nothing but Mnemic Enterprise, which carry the marker under their title.
$editionPage = [regex]::new('^(?:Clustering/.+|licensing)\.md$')
# A shell command's flag: a word that opens with - or -- and a letter. A command ends at a pipe, a list
# operator or a substitution, and PowerShell's operators, such as -eq, are no flags.
$shellFlag = [regex]::new('(?<![^\s(])--?[A-Za-z][\w-]*')
$shellQuoted = [regex]::new('"(?:[^"\\`]|[\\`].)*"|''[^'']*''')
$shellSeparator = [regex]::new('\|\||&&|\||;|\$\(|[()`]')
$powerShellOperators = [System.Collections.Generic.HashSet[string]]::new([string[]]@('-eq', '-ne', '-gt', '-ge', '-lt', '-le', '-and', '-or', '-xor', '-not', '-like', '-notlike', '-match', '-notmatch', '-cmatch', '-replace', '-creplace', '-split', '-join', '-contains', '-notcontains', '-in', '-notin', '-is', '-isnot', '-as', '-f', '-band', '-bor', '-ceq', '-cne', '-clike'), [System.StringComparer]::OrdinalIgnoreCase)
# The identifiers and phrases that name the TLS fingerprint a pin wherever they stand: in a sentence, a
# table row, a heading or a code line, whatever the text around them is about.
$tlsPinIdentifier = [regex]::new('MNEMIC_TLS_PIN|MNEMIC_TEST_TLS_PIN|--pin\b|tls\.pin\b|CertificatePin|certificate_pin|PinnedServerCertificate|PinnedSha256|PinError|ParsePin|certificate[ -]pin|pinned[ -]certificates?|\bpin(?:s|ned|ning)?\s+(?:(?:the|a|its|one)\s+)?(?:server.s\s+)?certificates?\b|TlsOptions\(\s*pin\b', 'IgnoreCase')
# A pin word: pin, pins, pinned or pinning, as a word or as a part of an identifier (CertificatePin,
# with_certificate_pin, MNEMIC_TLS_PIN, .pin(...), pin=...). MQL's PIN and PINNED are capitals of their
# own and are no part of a longer name, and a pinned reference (pinned reference, PinnedReference,
# PinnedRef<T>) is MQL's, so neither is one.
$pinWord = [regex]::new('(?:(?<![A-Za-z])[Pp]in(?:s|ned|ning)?|(?<=[a-z])Pin(?:s|ned|ning)?|(?<=_)PIN(?:S|NED|NING)?(?![A-Z])|(?<![A-Za-z])PIN(?:S|NED|NING)?(?=_))(?![a-z])(?![\s_-]*(?i:ref(?:erences?|s)?)(?![a-z]))')
# Text about TLS names certificates, TLS, tcps, fingerprints, SHA-256, SPKI or the handshake, as a word or
# inside an identifier (ServerCertificateValidator, TlsOptions, TLSConfig). A pin word counts only where
# its paragraph, its table row, its code block, a heading above it or, for a heading, its section is
# about TLS, so "pin the image to a release tag" passes.
$tlsContext = [regex]::new('(?i:certificate|fingerprint|handshake|sha-?256|x\.?509)|(?<![A-Za-z])(?:m?TLS|Tls|tls|SSL|Ssl|ssl|SPKI|Spki|spki|tcps|[Cc]erts?)(?![a-z])')
$bannedPhrases = @(
    @{ Pattern = [regex]::new('\bnaturally\b', 'IgnoreCase'); Message = "drop 'naturally' (rule 10)." }
    @{ Pattern = [regex]::new('\btransparently\b', 'IgnoreCase'); Message = "drop 'transparently': say what happens (rule 10)." }
    @{ Pattern = [regex]::new('\bsimply\b', 'IgnoreCase'); Message = "drop 'simply' (rule 10)." }
    @{ Pattern = [regex]::new('\bjust\b', 'IgnoreCase'); Message = "drop 'just' (rule 10)." }
    @{ Pattern = [regex]::new('\balike\b', 'IgnoreCase'); Message = "'alike' is banned: name what is the same (rule 10)." }
    @{ Pattern = [regex]::new('\ba clear error\b', 'IgnoreCase'); Message = "name the error and its code instead of 'a clear error' (rules 10 and 11)." }
    @{ Pattern = [regex]::new('\bexactly what\b(?:\W+\w+){0,8}?\W+needs?\b', 'IgnoreCase'); Message = "'exactly what ... need' is banned: say what it does (rule 10)." }
    @{ Pattern = [regex]::new('(?<!\S)(?!(?:is|are|was|were|be|been|being|not|also|already|always|never|only|automatically)\s)\S+\s+included(?=\s*(?:[,.;:)\]|]|$))', 'IgnoreCase'); Message = "write 'including X' before the noun, not 'X included' after it (rule 10)." }
    @{ Pattern = [regex]::new('\bno longer\b', 'IgnoreCase'); Message = "'no longer' reads as history: state the behaviour as it is, such as 'cannot' (rule 26)." }
    @{ Pattern = [regex]::new('(?<!\b(?:is|are|was|were|be|been|being|get|gets|got)\s+)\bused to\b', 'IgnoreCase'); Message = "'used to' reads as history: state the behaviour as it is, or write 'that <verb>s' (rule 26)." }
    @{ Pattern = [regex]::new('\bpreviously\b', 'IgnoreCase'); Message = "'previously' reads as history: state the behaviour as it is, or write 'earlier' (rule 26)." }
    @{ Pattern = [regex]::new('\bnew in\b(?![\w-])', 'IgnoreCase'); Message = "'new in' is history wording: describe what is shipped (rule 26)." }
    @{ Pattern = [regex]::new('\bfree (?:server|version|edition|product|image|client)s?\b', 'IgnoreCase'); Message = "the product is 'Mnemic': write 'a server without the add-on', or name what is meant (rule 28)." }
    @{ Pattern = [regex]::new('\b(?:community|open[- ]source|paid|commercial) (?:edition|version|server)s?\b', 'IgnoreCase'); Message = "the editions are 'Mnemic' and 'Mnemic Enterprise' (rule 28)." }
)

# One pass decides whether a text holds any banned phrase; only then does each pattern run on it.
$bannedAny = [regex]::new([string]::Join('|', @($bannedPhrases | ForEach-Object { '(?:' + $_.Pattern.ToString() + ')' })), 'IgnoreCase')

$classWords = @{ guide = 'a guide'; reference = 'the reference'; specification = 'a specification' }
$sentenceLimits = @{ guide = 40; reference = 60; specification = 60 }
$paragraphLimits = @{ guide = 120; reference = 200; specification = 200 }
$codeWidthLimit = 100
$tabWidth = 4

function Get-CodeWidth {
    param([string] $Line)

    $text = $Line.TrimEnd()
    if($text.Contains("`t")) {
        $builder = [System.Text.StringBuilder]::new()
        foreach($character in $text.ToCharArray()) {
            if($character -eq "`t") {
                [void]$builder.Append(' ', $tabWidth - ($builder.Length % $tabWidth))
            } else {
                [void]$builder.Append($character)
            }
        }
        $text = $builder.ToString()
    }
    if($text.Length -le $codeWidthLimit) {
        return $text.Length
    }
    [System.Globalization.StringInfo]::new($text).LengthInTextElements
}

function Resolve-Link {
    param([string] $Page, [string] $Target)

    $target = $Target
    $cut = $target.IndexOfAny([char[]]@('#', '?'))
    if($cut -ge 0) {
        $target = $target.Substring(0, $cut)
    }
    if($target.Length -eq 0 -or $target -match '^[A-Za-z][A-Za-z0-9+.-]*:' -or $target.StartsWith('/')) {
        return $null
    }
    $parts = [System.Collections.Generic.List[string]]::new()
    $directory = $Page.LastIndexOf('/')
    if($directory -ge 0) {
        foreach($part in $Page.Substring(0, $directory).Split('/')) {
            $parts.Add($part)
        }
    }
    foreach($part in $target.Replace('\', '/').Split('/')) {
        if($part -ceq '..') {
            if($parts.Count -gt 0) {
                $parts.RemoveAt($parts.Count - 1)
            }
        } elseif($part.Length -gt 0 -and $part -cne '.') {
            $parts.Add($part)
        }
    }
    [string]::Join('/', $parts)
}

# A violation's key names it by its rule and its text. -Bound marks one whose key holds no text of the
# page's own, only a fixed phrase or a heading: a missing client link, an empty alert, a retired heading
# or a heading out of place. Its entry covers it on its own page only, since on another page the same
# key names another violation, not a moved one.
function Add-Violation {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $Rule,
        [int] $Line,
        [string] $Message,
        [string] $Key,
        [string] $Excerpt,
        [switch] $Bound
    )

    $Violations.Add(@{ Rule = $Rule; Line = $Line; Message = $Message; Key = $Key; Excerpt = (Get-Excerpt $Excerpt); Bound = [bool]$Bound })
}

# Reports each banned phrase of one text. The patterns run on the text with every code span as `code`,
# so words inside code never match; the message quotes the page's own words where the display text
# holds the same match.
function Add-BannedPhrase {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $PhraseText,
        [string] $Display,
        [string] $Key,
        [int] $Line
    )

    foreach($phrase in $bannedPhrases) {
        $shown = @($phrase.Pattern.Matches($Display))
        $occurrence = 0
        foreach($match in $phrase.Pattern.Matches($PhraseText)) {
            $words = if($occurrence -lt $shown.Count) { $shown[$occurrence].Value } else { $match.Value }
            $occurrence++
            Add-Violation $Violations 'banned-phrase' $Line "'$words': $($phrase.Message)" "$($match.Value)#$occurrence $Key" "'$words': $Display"
        }
    }
}

# Reports one unit of text, a sentence, a table row, a heading or a code line, that calls the TLS
# fingerprint a pin: by an identifier wherever it stands, or by a pin word where the text is about TLS.
# $Text is the unit as a reader sees it, with each code span's content and each link's text.
function Add-TlsPin {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $Kind,
        [string] $Text,
        [string] $Display,
        [int] $Line,
        [bool] $AboutTls
    )

    $match = $tlsPinIdentifier.Match($Text)
    if($match.Success) {
        $message = "'$($match.Value)' names the TLS certificate's fingerprint a pin: write fingerprint (rule 27)."
    } elseif($AboutTls) {
        $match = $pinWord.Match($Text)
        if(-not $match.Success) {
            return
        }
        $message = "'$($match.Value)' in text about TLS: the server's certificate has a fingerprint, never a pin (rule 27)."
    } else {
        return
    }
    Add-Violation $Violations 'tls-pin' $Line $message "$Kind $(Get-Key $Text)" $Display
}

# Whether a piece of text holds a TLS pin to report: an identifier, or a pin word in text about TLS.
function Test-TlsPinCandidate {
    param([string] $Text, [bool] $AboutTls)

    $tlsPinIdentifier.IsMatch($Text) -or ($AboutTls -and $pinWord.IsMatch($Text))
}

# A text as a reader sees it, for a context or a TLS check: each link as its text and each code span as
# its content.
function Get-ReadText {
    param([string] $Text)

    $code = [System.Collections.Generic.List[string]]::new()
    Expand-Code (ConvertTo-Masked $Text $code) $code 'context'
}

# Checks the sentences and the paragraph of one prose unit: a paragraph, a list item or a paragraph of a
# blockquote. The phrase, TLS and summary checks run on the whole paragraph first, and on its sentences
# only when the paragraph holds a match. A sentence's pin word counts when its paragraph, or a heading
# above it ($UnderTlsHeading), is about TLS.
function Get-ProseSentence {
    param([System.Collections.Generic.List[object]] $Segments)

    # The sentences: each one's line, word count and where its text lies in the masked text. A
    # sentence's key and display text are read from that span only when a check reports it.
    $code = [System.Collections.Generic.List[string]]::new()
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach($segment in $Segments) {
        $parts.Add((ConvertTo-Masked $segment.Text $code))
    }
    $masked = [string]::Join("`n", $parts)
    $weights = [int[]]::new($code.Count)
    for($index = 0; $index -lt $code.Count; $index++) {
        $weights[$index] = [System.Math]::Max(1, $codeWord.Matches($code[$index]).Count)
    }
    $starts = [System.Collections.Generic.List[int]]::new()
    $ends = [System.Collections.Generic.List[int]]::new()
    $start = 0
    foreach($break in $sentenceBreak.Matches($masked)) {
        $starts.Add($start)
        $ends.Add($break.Index)
        $start = $break.Index + $break.Length
    }
    $starts.Add($start)
    $ends.Add($masked.Length)
    $sentences = [System.Collections.Generic.List[object]]::new()
    for($index = 0; $index -lt $starts.Count; $index++) {
        $text = $masked.Substring($starts[$index], $ends[$index] - $starts[$index])
        $trimmed = $text.TrimStart()
        $first = $starts[$index] + $text.Length - $trimmed.Length
        $trimmed = $trimmed.TrimEnd()
        if($trimmed.Length -eq 0) {
            continue
        }
        $words = $word.Matches($placeholder.Replace($trimmed, ' ')).Count
        if($trimmed.IndexOf([char]1) -ge 0) {
            foreach($match in $placeholder.Matches($trimmed)) {
                $words += $weights[[int]$match.Groups[1].Value]
            }
        }
        if($words -eq 0) {
            continue
        }
        $offset = 0
        if($Segments.Count -gt 1) {
            $offset = $masked.Substring(0, $first).Split("`n").Length - 1
        }
        $sentences.Add(@{ Line = $Segments[[System.Math]::Min($offset, $Segments.Count - 1)].Line; Words = $words; Start = $first; Length = $trimmed.Length })
    }
    @{ Masked = $masked; Code = $code; Sentences = $sentences }
}

# Reports each sentence of one prose unit or table cell that joins clauses with a semicolon: a ';' outside
# code with more text after it in the unit. A list item that ends with ';' passes, since nothing follows
# it, and so does an HTML entity such as '&amp;'.
function Add-Semicolon {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [hashtable] $Prose,
        [string] $Kind
    )

    $masked = $Prose.Masked
    if($masked.IndexOf(';') -lt 0) {
        return
    }
    $reported = [System.Collections.Generic.HashSet[int]]::new()
    foreach($match in $joiningSemicolon.Matches($masked)) {
        if($entityEnd.IsMatch($masked.Substring(0, $match.Index + 1))) {
            continue
        }
        for($index = 0; $index -lt $Prose.Sentences.Count; $index++) {
            $sentence = $Prose.Sentences[$index]
            if($match.Index -ge $sentence.Start -and $match.Index -lt $sentence.Start + $sentence.Length) {
                if($reported.Add($index)) {
                    $text = $masked.Substring($sentence.Start, $sentence.Length)
                    $context = Expand-Code $text $Prose.Code 'context'
                    Add-Violation $Violations 'semicolon' $sentence.Line 'a semicolon joins two clauses: end the sentence there, or make the parts a list (rule 7).' "$Kind $($keySpace.Replace($context, ' '))" "$(Expand-Code $text $Prose.Code 'display')"
                }
                break
            }
        }
    }
}

function Test-Prose {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [System.Collections.Generic.List[object]] $Segments,
        [string] $Class,
        [bool] $UnderTlsHeading
    )

    $prose = Get-ProseSentence $Segments
    $masked = $prose.Masked
    $code = $prose.Code
    $sentences = $prose.Sentences
    if($sentences.Count -eq 0) {
        return
    }
    Add-Semicolon $Violations $prose 'prose'
    $sentenceLimit = $sentenceLimits[$Class]
    $paragraphWords = 0
    foreach($sentence in $sentences) {
        $paragraphWords += $sentence.Words
        if($sentence.Words -gt $sentenceLimit) {
            $text = $masked.Substring($sentence.Start, $sentence.Length)
            $key = $keySpace.Replace((Expand-Code $text $code 'context'), ' ')
            Add-Violation $Violations 'sentence-length' $sentence.Line "$($sentence.Words) words; a sentence in $($classWords[$Class]) has at most $sentenceLimit. Split it (rule 5)." $key "$($sentence.Words) words: $(Expand-Code $text $code 'display')"
        }
    }
    if($code.Count -eq 0) {
        $phraseAll = $masked
        $contextAll = $masked
    } else {
        $phraseAll = Expand-Code $masked $code 'phrase'
        $contextAll = Expand-Code $masked $code 'context'
    }
    $checkBanned = $bannedAny.IsMatch($phraseAll)
    $aboutTls = $UnderTlsHeading -or $tlsContext.IsMatch($contextAll)
    $checkTls = Test-TlsPinCandidate $contextAll $aboutTls
    $checkRetired = $inThisSection.IsMatch($contextAll)
    if($checkBanned -or $checkTls -or $checkRetired) {
        foreach($sentence in $sentences) {
            $text = $masked.Substring($sentence.Start, $sentence.Length)
            $phraseText = Expand-Code $text $code 'phrase'
            $context = Expand-Code $text $code 'context'
            $key = $keySpace.Replace($context, ' ')
            if($checkBanned -and $bannedAny.IsMatch($phraseText)) {
                Add-BannedPhrase $Violations $phraseText (Expand-Code $text $code 'display') $key $sentence.Line
            }
            if($checkTls) {
                Add-TlsPin $Violations 'prose' $context (Expand-Code $text $code 'display') $sentence.Line $aboutTls
            }
            if($checkRetired -and $inThisSection.IsMatch($context)) {
                $checkRetired = $false
                Add-Violation $Violations 'retired-section' $sentence.Line "an 'In this section' summary is retired: open the page with one plain sentence on what the reader can do (rule 2)." "in-this-section $key" (Expand-Code $text $code 'display')
            }
        }
    }
    $paragraphLimit = $paragraphLimits[$Class]
    if($paragraphWords -gt $paragraphLimit) {
        $key = $keySpace.Replace($contextAll.Trim(), ' ')
        Add-Violation $Violations 'paragraph-length' $Segments[0].Line "$paragraphWords words; a paragraph in $($classWords[$Class]) has at most $paragraphLimit. Give a second topic its own paragraph or subheading (rule 6)." $key "$paragraphWords words: $(Expand-Code $masked $code 'display')"
    }
}

# Cuts a table row into its cells at each '|' outside a code span that no backslash escapes.
function Split-TableRow {
    param([string] $Row)

    $text = $Row.Trim()
    $spans = @($codeSpan.Matches($text))
    $cells = [System.Collections.Generic.List[string]]::new()
    $builder = [System.Text.StringBuilder]::new()
    $span = 0
    for($index = 0; $index -lt $text.Length; $index++) {
        while($span -lt $spans.Count -and $spans[$span].Index + $spans[$span].Length -le $index) {
            $span++
        }
        $inCode = $span -lt $spans.Count -and $spans[$span].Index -le $index
        $character = $text[$index]
        if($character -eq '|' -and -not $inCode -and ($index -eq 0 -or $text[$index - 1] -ne [char]92)) {
            $cells.Add($builder.ToString())
            [void]$builder.Clear()
        } else {
            [void]$builder.Append($character)
        }
    }
    $cells.Add($builder.ToString())
    # A row that opens or ends with a pipe has no cell before the first or after the last.
    if($text.StartsWith('|')) {
        $cells.RemoveAt(0)
    }
    if($text.EndsWith('|') -and $text.Length -gt 1 -and $text[$text.Length - 2] -ne [char]92 -and $cells.Count -gt 0) {
        $cells.RemoveAt($cells.Count - 1)
    }
    , $cells.ToArray()
}

# Checks each cell of one table row as the sentences it holds: none over the page class's sentence limit
# (rule 5) and none joining clauses with a semicolon (rule 7). A cell that is one MQL string is a value.
function Test-TableCell {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $Row,
        [int] $Line,
        [string] $Class
    )

    $limit = $sentenceLimits[$Class]
    foreach($cell in (Split-TableRow $Row)) {
        # An empty cell holds nothing. A cell that is one MQL string, as a Returns table's value is, or one code span,
        # as a message a program prints is, holds output as it is written, which is no sentence of the page.
        if($cell.Trim().Length -eq 0 -or $mqlStringCell.IsMatch($cell) -or $codeSpanCell.IsMatch($cell)) {
            continue
        }
        $segments = [System.Collections.Generic.List[object]]::new()
        $segments.Add(@{ Text = $cell.Trim(); Line = $Line })
        $prose = Get-ProseSentence $segments
        foreach($sentence in $prose.Sentences) {
            if($sentence.Words -gt $limit) {
                $text = $prose.Masked.Substring($sentence.Start, $sentence.Length)
                $key = $keySpace.Replace((Expand-Code $text $prose.Code 'context'), ' ')
                Add-Violation $Violations 'cell-length' $Line "$($sentence.Words) words in a table cell; a sentence in $($classWords[$Class]) has at most $limit. Split it, or move the detail below the table (rule 5)." "cell $key" "$($sentence.Words) words: $(Expand-Code $text $prose.Code 'display')"
            }
        }
        Add-Semicolon $Violations $prose 'cell'
    }
}

# How many parentheses are open at an offset of a text, never below zero.
function Get-ParenthesisDepth {
    param([string] $Text, [int] $Offset)

    $depth = 0
    for($index = 0; $index -lt $Offset; $index++) {
        if($Text[$index] -eq '(') {
            $depth++
        } elseif($Text[$index] -eq ')' -and $depth -gt 0) {
            $depth--
        }
    }
    $depth
}

# Reports a code line of a client program whose MQL holds two or more clauses: its strings' MQL, or the
# line itself when it opens with a clause, as a line inside a multi-line string does (rule 19).
function Test-MqlClauseLine {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $CodeLine,
        [int] $Line
    )

    $texts = [System.Collections.Generic.List[string]]::new()
    if($mqlLineStart.IsMatch($CodeLine)) {
        $texts.Add($CodeLine)
    } else {
        foreach($match in $codeString.Matches($CodeLine)) {
            $texts.Add($match.Value.Substring(1, $match.Value.Length - 2))
        }
    }
    foreach($text in $texts) {
        $mql = $mqlString.Replace($bracketedName.Replace($text, ' '), ' ')
        # A clause of a subquery or of an expression inside parentheses, such as an array edit's WHERE, is the
        # outer clause's part.
        $clauses = @($mqlClause.Matches($mql) | Where-Object { (Get-ParenthesisDepth $mql $_.Index) -eq 0 })
        if($clauses.Count -ge 2) {
            $names = [string]::Join(' and ', @($clauses | Select-Object -First 2 | ForEach-Object { $whitespace.Replace($_.Value, ' ') }))
            Add-Violation $Violations 'mql-clause-line' $Line "$names on one line: write MQL in client code as a multi-line string, one clause a line (rule 19)." "code $(Get-Key $CodeLine)" $CodeLine.Trim()
            return
        }
    }
}

# Reports a shell code line holding a command with two or more flags (rule 19). A comment line holds none.
function Test-ShellFlagLine {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $CodeLine,
        [int] $Line,
        [bool] $PowerShell
    )

    $trimmed = $CodeLine.Trim()
    if($trimmed.Length -eq 0 -or $trimmed.StartsWith('#')) {
        return
    }
    foreach($command in $shellSeparator.Split($shellQuoted.Replace($trimmed, ' '))) {
        $flags = @($shellFlag.Matches($command) | Where-Object { -not ($PowerShell -and $powerShellOperators.Contains($_.Value)) })
        if($flags.Count -ge 2) {
            Add-Violation $Violations 'shell-flag-line' $Line "$($flags[0].Value) and $($flags[1].Value) on one line: give each flag of a command its own line (rule 19)." "code $(Get-Key $CodeLine)" $trimmed
            return
        }
    }
}

# Checks the banned phrases of a text that is not prose for length, a heading or a table row, and with a
# $TlsKind, its TLS pin too: a pin word counts when the text itself is about TLS, or $AboutTls says
# that what it stands under is.
function Test-Phrase {
    param(
        [System.Collections.Generic.List[object]] $Violations,
        [string] $Text,
        [int] $Line,
        [string] $TlsKind = '',
        [bool] $AboutTls = $false
    )

    $code = [System.Collections.Generic.List[string]]::new()
    $masked = ConvertTo-Masked $Text $code
    $phraseText = Expand-Code $masked $code 'phrase'
    if($bannedAny.IsMatch($phraseText)) {
        Add-BannedPhrase $Violations $phraseText (Expand-Code $masked $code 'display') (Get-Key (Expand-Code $masked $code 'context')) $Line
    }
    if($TlsKind.Length -gt 0) {
        $readText = Expand-Code $masked $code 'context'
        $aboutTls = $AboutTls -or $tlsContext.IsMatch($readText)
        if(Test-TlsPinCandidate $readText $aboutTls) {
            Add-TlsPin $Violations $TlsKind $readText (Expand-Code $masked $code 'display') $Line $aboutTls
        }
    }
}

# Whether the section a heading opens, down to the next heading of its level or above, is about TLS.
function Test-SectionAboutTls {
    param([System.Collections.Generic.List[object]] $Blocks, [int] $HeadingIndex)

    $level = $Blocks[$HeadingIndex].Level
    for($index = $HeadingIndex + 1; $index -lt $Blocks.Count; $index++) {
        $block = $Blocks[$index]
        $texts = [System.Collections.Generic.List[string]]::new()
        switch($block.Type) {
            'heading' {
                if($block.Level -le $level) {
                    return $false
                }
                $texts.Add((Get-ReadText $block.Text))
            }
            'prose' {
                foreach($segment in $block.Segments) {
                    $texts.Add((Get-ReadText $segment.Text))
                }
            }
            'quote' {
                foreach($paragraph in $block.Paragraphs) {
                    foreach($segment in $paragraph) {
                        $texts.Add((Get-ReadText $segment.Text))
                    }
                }
            }
            'table' {
                foreach($row in $block.Rows) {
                    $texts.Add((Get-ReadText $row.Text))
                }
            }
            'fence' {
                $texts.Add($block.Info)
                $texts.Add([string]::Join("`n", $block.Content))
            }
        }
        foreach($text in $texts) {
            if($tlsContext.IsMatch($text)) {
                return $true
            }
        }
    }
    $false
}

# Reads one marker of rule 28. Returns its capabilities as one text, which names its scope, or what is wrong
# with its form.
function Read-EditionMarker {
    param([System.Collections.Generic.List[object]] $Segments)

    $match = $editionMarker.Match($Segments[0].Text)
    if($Segments.Count -gt 1 -or -not $match.Success) {
        return @{ Scope = $null; Problem = "write it as a paragraph of its own, 'Available in: **Mnemic Enterprise**, license capability ``cluster``.', or 'Available in: **Mnemic Enterprise**.' where none is needed" }
    }
    $names = @([regex]::Matches($match.Groups['one'].Value + $match.Groups['many'].Value, '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value })
    foreach($name in $names) {
        if($editionCapabilities -cnotcontains $name) {
            return @{ Scope = $null; Problem = "'$name' is no license capability: a license names $($editionCapabilities -join ' and ')" }
        }
    }
    $distinct = @($names | Sort-Object -CaseSensitive -Unique)
    if($distinct.Count -ne $names.Count) {
        return @{ Scope = $null; Problem = 'name each license capability once' }
    }
    @{ Scope = 'Enterprise ' + ($distinct -join ' '); Problem = $null }
}

# Whether a text opens with a link to another page that carries the marker under its title.
function Test-EditionLink {
    param([string] $Page, [string] $Text)

    $link = $openingLink.Match($Text)
    if(-not $link.Success) {
        return $false
    }
    $target = Resolve-Link $Page $link.Groups[1].Value
    -not [string]::IsNullOrEmpty($target) -and $target -cne $Page -and $script:editionPages.Contains($target)
}

# How many badges a text holds outside its code spans.
function Get-BadgeCount {
    param([string] $Text)

    $editionBadge.Matches($codeSpan.Replace($Text, ' ')).Count
}

# Rule 28: what needs Mnemic Enterprise says so once, in the exact form the site reads. A marker stands
# directly under its heading and holds down to the next heading of its level or above. Where none holds, a
# table row carries the badge at the end of its first cell, and a list item after the link it opens with.
function Test-Edition {
    param([System.Collections.Generic.List[object]] $Violations, [System.Collections.Generic.List[object]] $Blocks, [string] $Page)

    $rowForm = "end the row's first cell with the badge, '| <feature> **Enterprise** |', and write it nowhere else in the row"
    $itemForm = "write the item as '- [<page>](<link>) $([char]0x2014) **Enterprise.** <what it is>'"
    # The marker each heading level carries, by its capabilities.
    $scopes = [string[]]::new(7)
    $heading = $null
    $title = $null
    $titleMarked = $false
    for($blockIndex = 0; $blockIndex -lt $Blocks.Count; $blockIndex++) {
        $block = $Blocks[$blockIndex]
        $marked = $false
        foreach($scope in $scopes) {
            if(-not [string]::IsNullOrEmpty($scope)) {
                $marked = $true
            }
        }
        switch($block.Type) {
            'heading' {
                for($level = $block.Level; $level -lt $scopes.Length; $level++) {
                    $scopes[$level] = ''
                }
                $heading = $block
                if($null -eq $title -and $block.Level -eq 1) {
                    $title = $block
                }
                if((Get-BadgeCount $block.Text) -gt 0) {
                    Add-Violation $Violations 'edition-marker' $block.Line 'a heading carries no badge: put the marker in a paragraph under it (rule 28).' "heading $(Get-Key $block.Text)" $block.Text
                }
            }
            'prose' {
                $start = $null
                foreach($segment in $block.Segments) {
                    if($null -eq $start -and $editionMarkerStart.IsMatch($segment.Text)) {
                        $start = $segment
                    }
                }
                if($null -ne $start) {
                    $underHeading = $block.Kind -ceq 'paragraph' -and $blockIndex -gt 0 -and [object]::ReferenceEquals($Blocks[$blockIndex - 1], $heading)
                    $marker = Read-EditionMarker $block.Segments
                    $problem = $marker.Problem
                    if($null -eq $problem -and -not $underHeading) {
                        $problem = 'a marker stands directly under the heading of what it marks, with nothing between them'
                    } elseif($null -eq $problem -and $block.Line -lt $heading.Line + 2) {
                        $problem = 'leave a blank line between the heading and its marker'
                    }
                    if($underHeading) {
                        $around = ''
                        for($level = 1; $level -lt $heading.Level; $level++) {
                            if(-not [string]::IsNullOrEmpty($scopes[$level])) {
                                $around = $scopes[$level]
                            }
                        }
                        if($null -eq $problem -and $marker.Scope -ceq $around) {
                            $problem = 'the page or the section around it carries the same marker: a section carries its own only for another capability'
                        }
                        # A marker with a fault still marks its heading, so that one fault is reported once.
                        $scopes[$heading.Level] = if($null -eq $marker.Scope) { 'unread' } else { $marker.Scope }
                        if([object]::ReferenceEquals($heading, $title)) {
                            $titleMarked = $true
                        }
                    }
                    if($null -ne $problem) {
                        Add-Violation $Violations 'edition-marker' $start.Line "$problem (rule 28)." "marker $(Get-Key $start.Text)" $start.Text -Bound
                    }
                } else {
                    $text = $block.Segments[0].Text
                    $badges = 0
                    $line = $block.Line
                    foreach($segment in $block.Segments) {
                        $count = Get-BadgeCount $segment.Text
                        if($count -gt 0 -and $badges -eq 0) {
                            $line = $segment.Line
                        }
                        $badges += $count
                    }
                    $problem = $null
                    if($badges -gt 0 -and $marked) {
                        $problem = 'the page or the section carries the marker, so nothing in it takes the badge'
                    } elseif($badges -gt 0 -and $block.Kind -cne 'item') {
                        $problem = 'the badge belongs to a table row or a list item: mark a section with the marker under its heading'
                    } elseif($badges -gt 1 -or ($badges -eq 1 -and -not $editionItem.IsMatch($text))) {
                        $problem = $itemForm
                    } elseif($badges -eq 0 -and -not $marked -and $block.Kind -ceq 'item' -and (Test-EditionLink $Page $text)) {
                        $problem = "the page it opens needs Mnemic Enterprise: $itemForm"
                    }
                    if($null -ne $problem) {
                        Add-Violation $Violations 'edition-marker' $line "$problem (rule 28)." "badge $(Get-Key $text)" $text
                    }
                }
            }
            'quote' {
                foreach($paragraph in $block.Paragraphs) {
                    foreach($segment in $paragraph) {
                        if($editionMarkerStart.IsMatch($segment.Text) -or (Get-BadgeCount $segment.Text) -gt 0) {
                            Add-Violation $Violations 'edition-marker' $segment.Line 'a quotation or a notice carries no marker: put it in a paragraph under the heading (rule 28).' "quote $(Get-Key $segment.Text)" $segment.Text
                            break
                        }
                    }
                }
            }
            'table' {
                foreach($row in $block.Rows) {
                    $header = [object]::ReferenceEquals($row, $block.Rows[0])
                    $badges = Get-BadgeCount $row.Text
                    $cells = Split-TableRow $row.Text
                    $first = if($cells.Length -gt 0) { $cells[0] } else { '' }
                    $holdsMarker = $false
                    foreach($cell in $cells) {
                        if($editionMarkerStart.IsMatch($cell)) {
                            $holdsMarker = $true
                        }
                    }
                    $problem = $null
                    if($holdsMarker) {
                        $problem = "a table cell carries no marker: $rowForm"
                    } elseif($badges -gt 0 -and $marked) {
                        $problem = 'the page or the section carries the marker, so no row in it takes the badge'
                    } elseif($badges -gt 0 -and ($header -or $badges -gt 1 -or -not $editionCell.IsMatch($first))) {
                        $problem = $rowForm
                    } elseif($badges -eq 0 -and -not $marked -and (Test-EditionLink $Page $first)) {
                        $problem = "the page it opens needs Mnemic Enterprise: $rowForm"
                    }
                    if($null -ne $problem) {
                        Add-Violation $Violations 'edition-marker' $row.Line "$problem (rule 28)." "row $(Get-Key $row.Text)" $row.Text
                    }
                }
            }
        }
    }
    if($editionPage.IsMatch($Page) -and -not $titleMarked) {
        $line = if($null -eq $title) { 1 } else { $title.Line }
        Add-Violation $Violations 'edition-marker' $line "the page needs Mnemic Enterprise: put the marker, such as 'Available in: **Mnemic Enterprise**, license capability ``cluster``.', under its title (rule 28)." 'page unmarked' $Page -Bound
    }
}

function Get-PageViolation {
    param([string] $Page, [string[]] $Lines, [string[]] $Clients)

    $violations = [System.Collections.Generic.List[object]]::new()
    $class = Get-PageClass $Page
    # Rule 19 holds the code of the client guides, the cluster guides and the root guides, not of the reference, the
    # specifications or the release notes.
    $widthApplies = $Page.IndexOf('/') -lt 0 -or $Page -clike 'Clients/*' -or $Page -clike 'Clustering/*'
    $links = [System.Collections.Generic.List[string]]::new()

    $blocks = Read-Block $Lines
    $seeAlsoSeen = $false
    $inSeeAlso = $false
    $previousAlert = $false
    # The headings above the current block, by level, and whether one of them is about TLS.
    $headingPath = [string[]]::new(7)
    $underTlsHeading = $false
    for($blockIndex = 0; $blockIndex -lt $blocks.Count; $blockIndex++) {
        $block = $blocks[$blockIndex]
        switch($block.Type) {
            'heading' {
                $code = [System.Collections.Generic.List[string]]::new()
                $maskedHeading = ConvertTo-Masked $block.Text $code
                $text = (Expand-Code $maskedHeading $code 'display').Trim()
                $readText = (Expand-Code $maskedHeading $code 'context').Trim()
                for($level = $block.Level; $level -lt $headingPath.Length; $level++) {
                    $headingPath[$level] = ''
                }
                $headingPath[$block.Level] = $readText
                $underTlsHeading = $false
                foreach($heading in $headingPath) {
                    if(-not [string]::IsNullOrEmpty($heading) -and $tlsContext.IsMatch($heading)) {
                        $underTlsHeading = $true
                    }
                }
                if($tlsPinIdentifier.IsMatch($readText) -or $pinWord.IsMatch($readText)) {
                    $aboutTls = $underTlsHeading -or (Test-SectionAboutTls $blocks $blockIndex)
                    Add-TlsPin $violations 'heading' $readText $text $block.Line $aboutTls
                }
                if($detailedSyntax.IsMatch($text)) {
                    Add-Violation $violations 'retired-section' $block.Line "'Detailed syntax and execution' is retired: fold each part into the section it details (the MQL statement reference page anatomy)." "heading $(Get-Key $text)" $text -Bound
                } elseif($usagePitfalls.IsMatch($text)) {
                    Add-Violation $violations 'retired-section' $block.Line "'Usage pitfalls' is retired: call the section '## Common mistakes' and make it the section before See also (rule 23 and the MQL statement reference page anatomy)." "heading $(Get-Key $text)" $text -Bound
                }
                Test-Phrase $violations $block.Text $block.Line
                if($block.Level -le 2) {
                    if($seeAlsoSeen) {
                        Add-Violation $violations 'see-also-last' $block.Line "'$text' follows ## See also, which is the last section of a page: move it above See also (rule 23)." "heading $(Get-Key $text)" $text -Bound
                    }
                    $inSeeAlso = $block.Level -eq 2 -and $seeAlsoHeading.IsMatch($text)
                    if($inSeeAlso) {
                        $seeAlsoSeen = $true
                    }
                } elseif($inSeeAlso) {
                    Add-Violation $violations 'see-also-links' $block.Line "See also holds only links: move the heading '$text' above it (rule 23)." "heading $(Get-Key $text)" $text -Bound
                }
                $previousAlert = $false
            }
            'prose' {
                foreach($segment in $block.Segments) {
                    foreach($match in $linkTarget.Matches($segment.Text)) {
                        $links.Add($match.Groups[1].Value)
                    }
                }
                if($inSeeAlso) {
                    if($block.Kind -cne 'item') {
                        Add-Violation $violations 'see-also-links' $block.Line 'See also holds only list items that open with a link: move this paragraph above it (rule 23).' "paragraph $(Get-Key $block.Segments[0].Text)" $block.Segments[0].Text
                    } elseif(-not $opensWithLink.IsMatch($block.Segments[0].Text)) {
                        Add-Violation $violations 'see-also-links' $block.Line 'See also holds only list items that open with a link: start this item with its link (rule 23).' "item $(Get-Key $block.Segments[0].Text)" $block.Segments[0].Text
                    }
                }
                Test-Prose $violations $block.Segments $class $underTlsHeading
                $previousAlert = $false
            }
            'quote' {
                # A blockquote that opens with a code block has no first paragraph to read a marker from.
                if($block.Paragraphs.Count -eq 0 -or $block.Paragraphs[0].Count -eq 0) {
                    $previousAlert = $false
                } else {
                    $first = $block.Paragraphs[0][0]
                    $marker = $alertMarker.Match($first.Text)
                    $isAlert = $marker.Success
                    $paragraphs = [System.Collections.Generic.List[object]]::new()
                    foreach($paragraph in $block.Paragraphs) {
                        $paragraphs.Add($paragraph)
                    }
                    if($isAlert) {
                        $kind = $marker.Groups[1].Value
                        $rest = $marker.Groups[2].Value.Trim()
                        $firstParagraph = [System.Collections.Generic.List[object]]::new()
                        if($rest.Length -gt 0) {
                            $firstParagraph.Add(@{ Text = $rest; Line = $first.Line })
                        }
                        for($index = 1; $index -lt $block.Paragraphs[0].Count; $index++) {
                            $firstParagraph.Add($block.Paragraphs[0][$index])
                        }
                        $paragraphs[0] = $firstParagraph
                        $hasBody = $false
                        foreach($paragraph in $paragraphs) {
                            if($paragraph.Count -gt 0) {
                                $hasBody = $true
                            }
                        }
                        $excerpt = "[!$kind] $rest"
                        if($alertKinds -cnotcontains $kind) {
                            if($alertKinds -contains $kind) {
                                Add-Violation $violations 'alert-kind' $first.Line "write the alert marker in capitals, '[!$($kind.ToUpperInvariant())]' (rule 21)." "kind $kind $(Get-Key $rest)" $excerpt
                            } else {
                                Add-Violation $violations 'alert-kind' $first.Line "'[!$kind]' is no GitHub alert: use NOTE, TIP, IMPORTANT, WARNING or CAUTION (rule 21)." "kind $kind $(Get-Key $rest)" $excerpt
                            }
                        } elseif($rest.Length -gt 0) {
                            Add-Violation $violations 'alert-kind' $first.Line 'write the alert marker alone on its line and the body on the next (rule 21).' "inline $kind $(Get-Key $rest)" $excerpt
                        } elseif(-not $hasBody) {
                            Add-Violation $violations 'alert-kind' $first.Line 'the alert has no body: write it on the line after the marker (rule 21).' "empty $kind" $excerpt -Bound
                        }
                        if($previousAlert) {
                            $body = if($paragraphs[0].Count -gt 0) { $paragraphs[0][0].Text } else { '' }
                            Add-Violation $violations 'alert-adjacent' $first.Line 'a second notice in a row: keep one, or put the text they belong to between them (rule 21).' "after $kind $(Get-Key $body)" $excerpt
                        }
                    } elseif($first.Text.TrimStart().StartsWith('**') -and -not $inThisSection.IsMatch($first.Text)) {
                        Add-Violation $violations 'alert-kind' $first.Line "a notice is a GitHub alert: write '> [!IMPORTANT]', or another of the five kinds, on its own line and the body on the next (rule 21)." "bold $(Get-Key $first.Text)" $first.Text
                    }
                    if($inSeeAlso) {
                        Add-Violation $violations 'see-also-links' $block.Line 'See also holds only list items that open with a link: move this quote above it (rule 23).' "quote $(Get-Key $first.Text)" $first.Text
                    }
                    foreach($paragraph in $paragraphs) {
                        if($paragraph.Count -gt 0) {
                            foreach($segment in $paragraph) {
                                foreach($match in $linkTarget.Matches($segment.Text)) {
                                    $links.Add($match.Groups[1].Value)
                                }
                            }
                            Test-Prose $violations $paragraph $class $underTlsHeading
                        }
                    }
                    $previousAlert = $isAlert
                }
            }
            'table' {
                # A row's pin word counts when the row, the table's header or a heading above it is about TLS.
                $tableAboutTls = $underTlsHeading -or $tlsContext.IsMatch((Get-ReadText $block.Rows[0].Text))
                foreach($row in $block.Rows) {
                    foreach($match in $linkTarget.Matches($row.Text)) {
                        $links.Add($match.Groups[1].Value)
                    }
                    Test-Phrase $violations $row.Text $row.Line 'row' $tableAboutTls
                    Test-TableCell $violations $row.Text $row.Line $class
                }
                if($inSeeAlso) {
                    Add-Violation $violations 'see-also-links' $block.Line 'See also holds only list items that open with a link: move this table above it (rule 23).' "table $(Get-Key $block.Rows[0].Text)" $block.Rows[0].Text
                }
                $previousAlert = $false
            }
            'fence' {
                $info = $block.Info
                $language = ($whitespace.Split($info.Trim()))[0]
                if($language -eq 'mql') {
                    $statement = if($block.Content.Count -gt 0) { $block.Content[0] } else { $info }
                    Add-Violation $violations 'mql-fence' $block.Line "tag an MQL statement sql, never mql (rule 20)." "fence $(Get-Key ([string]::Join("`n", $block.Content)))" $statement
                }
                # A code line's pin word counts when its code block, or a heading above it, is about TLS.
                $content = [string]::Join("`n", $block.Content)
                if($tlsPinIdentifier.IsMatch($content) -or $pinWord.IsMatch($content)) {
                    $fenceAboutTls = $underTlsHeading -or $tlsContext.IsMatch($info) -or $tlsContext.IsMatch($content)
                    for($index = 0; $index -lt $block.Content.Count; $index++) {
                        $codeLine = $block.Content[$index]
                        if(Test-TlsPinCandidate $codeLine $fenceAboutTls) {
                            Add-TlsPin $violations 'code' $codeLine $codeLine.Trim() $block.ContentLines[$index] $fenceAboutTls
                        }
                    }
                }
                $generated = $generatedFence.IsMatch($quotedValue.Replace($info, ''))
                if($widthApplies -and -not $generated) {
                    $clientCode = $clientLanguages -contains $language
                    $shellCode = $shellLanguages -contains $language
                    $powerShellCode = $powerShellLanguages -contains $language
                    for($index = 0; $index -lt $block.Content.Count; $index++) {
                        if($clientCode) {
                            Test-MqlClauseLine $violations $block.Content[$index] $block.ContentLines[$index]
                        } elseif($shellCode) {
                            Test-ShellFlagLine $violations $block.Content[$index] $block.ContentLines[$index] $powerShellCode
                        }
                        $width = Get-CodeWidth $block.Content[$index]
                        if($width -gt $codeWidthLimit) {
                            Add-Violation $violations 'code-width' $block.ContentLines[$index] "$width characters; a code line has at most $codeWidthLimit. Break it, or mark generator output 'generated' in the fence's info string (rule 19)." "code $(Get-Key $block.Content[$index])" "$width characters: $($block.Content[$index].Trim())"
                        }
                    }
                }
                if($inSeeAlso) {
                    Add-Violation $violations 'see-also-links' $block.Line 'See also holds only list items that open with a link: move this code block above it (rule 23).' "fence $(Get-Key ([string]::Join("`n", $block.Content)))" $info
                }
                $previousAlert = $false
            }
            'linkdef' {
                $links.Add($block.Target)
            }
        }
    }

    Test-Edition $violations $blocks $Page

    # Rule 2: below its title, and below the marker of rule 28, a page opens with one sentence of at most
    # $openingLimit words.
    if(-not $Page.StartsWith('Protocol/', [System.StringComparison]::Ordinal) -and -not $Page.StartsWith('release-notes/', [System.StringComparison]::Ordinal)) {
        for($blockIndex = 0; $blockIndex -lt $blocks.Count; $blockIndex++) {
            if($blocks[$blockIndex].Type -ceq 'heading' -and $blocks[$blockIndex].Level -eq 1) {
                $opening = $null
                for($next = $blockIndex + 1; $next -lt $blocks.Count; $next++) {
                    $isMarker = $blocks[$next].Type -ceq 'prose' -and $blocks[$next].Segments.Count -eq 1 -and $editionMarkerStart.IsMatch($blocks[$next].Segments[0].Text)
                    if(-not $isMarker -and $blocks[$next].Type -cne 'html' -and $blocks[$next].Type -cne 'linkdef') {
                        $opening = $blocks[$next]
                        break
                    }
                }
                $title = $blocks[$blockIndex]
                if($null -eq $opening -or $opening.Type -cne 'prose' -or $opening.Kind -cne 'paragraph') {
                    $line = if($null -eq $opening) { $title.Line } else { $opening.Line }
                    Add-Violation $violations 'opening-sentence' $line 'open the page, below its title, with one sentence on what the reader can do (rule 2).' "opening $(Get-Key $title.Text)" $title.Text -Bound
                } else {
                    $prose = Get-ProseSentence $opening.Segments
                    if($prose.Sentences.Count -gt 0 -and $prose.Sentences[0].Words -gt $openingLimit) {
                        $first = $prose.Sentences[0]
                        $text = $prose.Masked.Substring($first.Start, $first.Length)
                        Add-Violation $violations 'opening-sentence' $first.Line "$($first.Words) words; a page's opening sentence has at most $openingLimit. Say what the reader can do, and move the rest to the next sentence (rule 2)." "opening $($keySpace.Replace((Expand-Code $text $prose.Code 'context'), ' '))" "$($first.Words) words: $(Expand-Code $text $prose.Code 'display')"
                    }
                }
                break
            }
        }
    }

    # Rule 23: a client topic page ends with See also.
    if($clientTopicPage.IsMatch($Page) -and -not $seeAlsoSeen) {
        $titleLine = 1
        foreach($block in $blocks) {
            if($block.Type -ceq 'heading') {
                $titleLine = $block.Line
                break
            }
        }
        Add-Violation $violations 'see-also-missing' $titleLine "a client topic page ends with '## See also': link the MQL topic, the conventions section and the sibling pages (rule 23)." 'see-also missing' 'See also' -Bound
    }

    $topic = [regex]::Match($Page, '^MqlReference/([a-z-]+)\.md$')
    if($topic.Success -and $clientTopics -ccontains $topic.Groups[1].Value) {
        $linked = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach($target in $links) {
            $resolved = Resolve-Link $Page $target
            if($null -ne $resolved) {
                [void]$linked.Add($resolved)
            }
        }
        $titleLine = 1
        foreach($block in $blocks) {
            if($block.Type -ceq 'heading') {
                $titleLine = $block.Line
                break
            }
        }
        foreach($client in $Clients) {
            $clientPage = "Clients/$client/$($topic.Groups[1].Value).md"
            if($script:pageSet.Contains($clientPage) -and -not $linked.Contains($clientPage)) {
                $name = if($client -ceq 'DotNet') { '.NET' } else { $client }
                Add-Violation $violations 'client-links' $titleLine "link the $name client's page on this topic, ../$clientPage, as every topic page links each client's (the MQL statement reference page anatomy)." "client $client $($topic.Groups[1].Value)" "../$clientPage" -Bound
            }
        }
    }

    foreach($violation in $violations) {
        $violation.Hash = Get-Hash "$($violation.Rule)`n$($violation.Key)"
        $violation.Page = $Page
    }
    , $violations
}

# ---------------------------------------------------------------------------------------------------
# Baselines

$utf8 = [System.Text.UTF8Encoding]::new($false)
$sha256 = [System.Security.Cryptography.SHA256]::Create()

function Get-Hash {
    param([string] $Text)

    $digest = $sha256.ComputeHash($utf8.GetBytes($Text))
    '{0:x2}{1:x2}{2:x2}{3:x2}' -f $digest[0], $digest[1], $digest[2], $digest[3]
}

function Get-BaselineFile {
    param([string] $Page)

    [System.IO.Path]::Combine($BaselineDirectory, ($Page + '.txt').Replace('/', [System.IO.Path]::DirectorySeparatorChar))
}

function Get-EntryLine {
    param([hashtable] $Violation)

    "$($Violation.Rule) $($Violation.Hash) $($Violation.Excerpt)".TrimEnd()
}

$entryLine = [regex]::new('^(\S+) ([0-9a-f]{8})(?: .*)?$')

function Read-Baseline {
    param([string] $File)

    $entries = [System.Collections.Generic.List[object]]::new()
    foreach($line in [System.IO.File]::ReadAllText($File).Replace("`r`n", "`n").Split("`n")) {
        $match = $entryLine.Match($line)
        if($match.Success) {
            $entries.Add(@{ Id = "$($match.Groups[1].Value) $($match.Groups[2].Value)"; Line = $line })
        } elseif($line.Trim().Length -gt 0 -and -not $line.StartsWith('#')) {
            throw "$($File): '$line' is no baseline entry; Test-DocsStyle.ps1 -UpdateBaseline writes the file."
        }
    }
    , $entries
}

$baselineReadme = @(
    '# Style baseline'
    ''
    'Each file here lists the style violations one page of the manual held when it was baselined, at the page''s path with `.txt` added. An entry is a violation''s rule, a hash of its text and an excerpt. It names no line, so an edit elsewhere on the page keeps it. The lint passes a violation an entry covers and fails any other, so a page''s violations can only fall.'
    ''
    'Only `.tooling/scripts/Test-DocsStyle.ps1` writes these files: `-Prune` drops the entries of fixed violations and moves those of moved ones, and `-UpdateBaseline` accepts the pages as they are. [The ratchet](../STYLE.md#the-ratchet) says when each one applies.'
) -join "`n"

function Write-BaselineFile {
    param([string] $File, [string] $Page, [string[]] $Entries)

    if($Entries.Length -eq 0) {
        if([System.IO.File]::Exists($File)) {
            [System.IO.File]::Delete($File)
        }
        return
    }
    $directory = [System.IO.Path]::GetDirectoryName($File)
    [void][System.IO.Directory]::CreateDirectory($directory)
    $header = "# Style violations $Page held when it was baselined; only Test-DocsStyle.ps1 writes this file (.tooling/STYLE.md#the-ratchet)."
    [System.IO.File]::WriteAllText($File, $header + "`n" + [string]::Join("`n", $Entries) + "`n", $utf8)
}

# ---------------------------------------------------------------------------------------------------
# Run

$pageList = [System.Collections.Generic.List[string]]::new()
foreach($page in (Get-PagePath $Root '')) {
    $pageList.Add($page)
}
$pageList.Sort([System.StringComparer]::Ordinal)
$script:pageSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$pageList.ToArray(), [System.StringComparer]::Ordinal)
# A client is a folder of Clients/ that holds a README.
$clients = [System.Collections.Generic.List[string]]::new()
foreach($page in $pageList) {
    $client = [regex]::Match($page, '^Clients/([^/]+)/README\.md$')
    if($client.Success) {
        $clients.Add($client.Groups[1].Value)
    }
}

# The pages that carry the marker of rule 28 under their title, which an item or a row that opens with a link
# to one says too.
$linesByPage = @{}
$titleMarker = [regex]::new('(?:^|\n)#[ \t][^\n]*\n\s*Available in: \*\*Mnemic Enterprise\*\*')
$script:editionPages = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
foreach($page in $pageList) {
    $text = [System.IO.File]::ReadAllText([System.IO.Path]::Combine($Root, $page.Replace('/', [System.IO.Path]::DirectorySeparatorChar))).Replace("`r`n", "`n")
    $linesByPage[$page] = $text.Split("`n")
    if($titleMarker.IsMatch($text)) {
        [void]$script:editionPages.Add($page)
    }
}

$violationsByPage = [ordered]@{}
foreach($page in $pageList) {
    $violationsByPage[$page] = Get-PageViolation $page $linesByPage[$page] $clients
}

$baselineExists = [System.IO.Directory]::Exists($BaselineDirectory)
$baselineByPage = @{}
if($baselineExists) {
    foreach($file in [System.IO.Directory]::GetFiles($BaselineDirectory, '*.txt', [System.IO.SearchOption]::AllDirectories)) {
        $page = $file.Substring($BaselineDirectory.Length + 1).Replace([System.IO.Path]::DirectorySeparatorChar, '/')
        $page = $page.Substring(0, $page.Length - '.txt'.Length)
        $baselineByPage[$page] = Read-Baseline $file
    }
}

# Each page's violations against its own entries first; then a violation no entry of its page covers
# takes an entry that another page does not use, which is how a moved violation keeps its baseline. A
# bound violation (Add-Violation) takes none: its key would name another page's violation.
$pool = @{}
$poolOrder = [System.Collections.Generic.List[string]]::new()
$stale = @{}
$allBaselinedPages = [System.Collections.Generic.List[string]]::new()
foreach($page in $baselineByPage.Keys) {
    $allBaselinedPages.Add($page)
}
$allBaselinedPages.Sort([System.StringComparer]::Ordinal)
foreach($page in $allBaselinedPages) {
    $remaining = @{}
    foreach($entry in $baselineByPage[$page]) {
        if($remaining.ContainsKey($entry.Id)) {
            $remaining[$entry.Id]++
        } else {
            $remaining[$entry.Id] = 1
        }
    }
    if($violationsByPage.Contains($page)) {
        foreach($violation in $violationsByPage[$page]) {
            $id = "$($violation.Rule) $($violation.Hash)"
            if($remaining.ContainsKey($id) -and $remaining[$id] -gt 0) {
                $remaining[$id]--
                $violation.Status = 'baselined'
            }
        }
    }
    foreach($id in $remaining.Keys) {
        for($count = 0; $count -lt $remaining[$id]; $count++) {
            if(-not $pool.ContainsKey($id)) {
                $pool[$id] = [System.Collections.Generic.Queue[string]]::new()
                $poolOrder.Add($id)
            }
            $pool[$id].Enqueue($page)
        }
    }
}
foreach($page in $pageList) {
    foreach($violation in $violationsByPage[$page]) {
        if(-not $violation.ContainsKey('Status')) {
            $id = "$($violation.Rule) $($violation.Hash)"
            if(-not $violation.Bound -and $pool.ContainsKey($id) -and $pool[$id].Count -gt 0) {
                $violation.Status = 'moved'
                $violation.From = $pool[$id].Dequeue()
            } else {
                $violation.Status = 'new'
            }
        }
    }
}
$staleCount = 0
foreach($id in $poolOrder) {
    foreach($source in $pool[$id]) {
        $staleCount++
        if($stale.ContainsKey($source)) {
            $stale[$source]++
        } else {
            $stale[$source] = 1
        }
    }
}

# A count with its noun, singular for one.
function Format-Count {
    param([int] $Count, [string] $Singular, [string] $Plural)

    if($Count -eq 1) {
        return "1 $Singular"
    }
    "$Count $Plural"
}

function Get-RelativeBaselinePath {
    if($BaselineDirectory.StartsWith($Root + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::Ordinal)) {
        return $BaselineDirectory.Substring($Root.Length + 1).Replace([System.IO.Path]::DirectorySeparatorChar, '/')
    }
    $BaselineDirectory
}

if($UpdateBaseline -or $Prune) {
    $changes = [System.Collections.Generic.List[object]]::new()
    $targets = [System.Collections.Generic.List[string]]::new()
    foreach($page in $pageList) {
        if(Test-InScope $page) {
            $targets.Add($page)
        }
    }
    foreach($page in $allBaselinedPages) {
        if(-not $script:pageSet.Contains($page) -and (Test-InScope $page)) {
            $targets.Add($page)
        }
    }
    foreach($page in $targets) {
        $kept = [System.Collections.Generic.List[string]]::new()
        $movedIn = 0
        if($violationsByPage.Contains($page)) {
            foreach($violation in $violationsByPage[$page]) {
                if($UpdateBaseline -or $violation.Status -cne 'new') {
                    $kept.Add((Get-EntryLine $violation))
                    if($violation.Status -ceq 'moved') {
                        $movedIn++
                    }
                }
            }
        }
        $kept.Sort([System.StringComparer]::Ordinal)
        $old = @{}
        if($baselineByPage.ContainsKey($page)) {
            foreach($entry in $baselineByPage[$page]) {
                if($old.ContainsKey($entry.Id)) {
                    $old[$entry.Id]++
                } else {
                    $old[$entry.Id] = 1
                }
            }
        }
        $added = 0
        foreach($line in $kept) {
            $id = $entryLine.Match($line).Groups[1].Value + ' ' + $entryLine.Match($line).Groups[2].Value
            if($old.ContainsKey($id) -and $old[$id] -gt 0) {
                $old[$id]--
            } else {
                $added++
            }
        }
        $removed = 0
        foreach($id in $old.Keys) {
            $removed += $old[$id]
        }
        Write-BaselineFile (Get-BaselineFile $page) $page $kept.ToArray()
        if($added -gt 0 -or $removed -gt 0) {
            $changes.Add([pscustomobject]@{ Page = $page; Added = $added; MovedIn = $movedIn; Removed = $removed })
        }
    }
    [void][System.IO.Directory]::CreateDirectory($BaselineDirectory)
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($BaselineDirectory, 'README.md'), $baselineReadme + "`n", $utf8)
    if($PassThru) {
        return $changes.ToArray()
    }
    $totalAdded = 0
    $totalMoved = 0
    $totalRemoved = 0
    foreach($change in $changes) {
        Write-Host "$($change.Page): +$($change.Added) ($($change.MovedIn) moved in), -$($change.Removed)"
        $totalAdded += $change.Added
        $totalMoved += $change.MovedIn
        $totalRemoved += $change.Removed
    }
    $mode = if($UpdateBaseline) { 'updated' } else { 'pruned' }
    Write-Host "Style baseline ${mode}: $(Format-Count ($totalAdded - $totalMoved) 'new entry' 'new entries'), $totalMoved moved, $totalRemoved removed, in $(Format-Count $changes.Count 'page' 'pages')."
    return
}

$failing = [System.Collections.Generic.List[object]]::new()
$passing = [System.Collections.Generic.List[object]]::new()
$unbaselined = 0
$unbaselinedPages = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
foreach($page in $pageList) {
    if(-not (Test-InScope $page)) {
        continue
    }
    $ordered = @($violationsByPage[$page] | Sort-Object -Property @{ Expression = { $_.Line } }, @{ Expression = { $_.Rule } }, @{ Expression = { $_.Hash } })
    foreach($violation in $ordered) {
        $zero = Test-RequireZero $violation.Rule $page
        $text = "$($page):$($violation.Line): $($violation.Rule): $($violation.Message)"
        $result = [pscustomobject]@{ Path = $page; Line = $violation.Line; Rule = $violation.Rule; Message = $violation.Message; Status = $violation.Status; Text = $text }
        if($zero -or $violation.Status -ceq 'new') {
            if(-not $zero -and -not $baselineExists) {
                $unbaselined++
                [void]$unbaselinedPages.Add($page)
            } else {
                $failing.Add($result)
            }
        } else {
            $passing.Add($result)
        }
    }
}
if($unbaselined -gt 0) {
    $baselinePath = Get-RelativeBaselinePath
    $message = "the manual has no style baseline to hold $(Format-Count $unbaselined 'violation' 'violations') in $(Format-Count $unbaselinedPages.Count 'page' 'pages') to. Test-DocsStyle.ps1 -UpdateBaseline writes it, and -RequireZero all lists them."
    $failing.Add([pscustomobject]@{ Path = $baselinePath; Line = 0; Rule = 'baseline'; Message = $message; Status = 'new'; Text = "${baselinePath}: baseline: $message" })
}

if($PassThru) {
    return $failing.ToArray()
}

foreach($result in $failing) {
    Write-Host $result.Text
}
if($IncludeBaselined) {
    foreach($result in $passing) {
        Write-Host "$($result.Text) ($($result.Status))"
    }
}
$checked = @($pageList | Where-Object { Test-InScope $_ }).Count
if($staleCount -gt 0) {
    Write-Host "$(Format-Count $staleCount 'baseline entry' 'baseline entries') in $(Format-Count $stale.Count 'page' 'pages') matched nothing: Test-DocsStyle.ps1 -Prune drops them."
}
if($failing.Count -gt 0) {
    $pages = @($failing | ForEach-Object { $_.Path } | Select-Object -Unique).Count
    Write-Host "Docs style failed: $(Format-Count $failing.Count 'violation' 'violations') in $(Format-Count $pages 'page' 'pages'), with $($passing.Count) baselined. .tooling/STYLE.md#the-style-lint explains each rule."
    exit 1
}
Write-Host "Docs style passed: $(Format-Count $checked 'page' 'pages'), $(Format-Count $passing.Count 'baselined violation' 'baselined violations')."
