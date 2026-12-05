<#
.SYNOPSIS
Walks a page of the manual: runs its shell blocks in page order, as written but for the substitutions a profile
lists, and checks that each block prints what the page shows.

.DESCRIPTION
The walker runs the page's bash blocks (bash, sh or shell), or with -Shell pwsh its PowerShell blocks (powershell,
pwsh, ps1 or ps), in page order and in one shell state: each block runs in a new Git Bash (bash on Linux) under
set -Eeuo pipefail, or in a new PowerShell with $ErrorActionPreference = 'Stop', and the working directory, the
environment, the variables and the functions a block leaves carry over to the next, as a reader's terminal keeps them.
A titled block (title="compose.yaml") is written as a file, a block whose info string carries no-run is shown but not
run, and the text block after a paragraph ending "It prints:" is compared with the block's standard output. A process
a block starts ends with the block: when the block's shell exits or runs out of time, the walker stops every process
the block started that still runs, and the transcript names them.

The profile lists every way the walk departs from the page: its literal substitutions, the environment it sets, the
blocks it retries, the commands it refuses to run and the containers, volumes and networks it removes when the walk
ends, whether it passed or not. The transcript lists each of them once, so "as written" means "as written but for
these". README.md beside this script describes the page rules, the profile format and the transcript.

Exit codes: 0 when every block ran and every output matched, 1 when the walk failed (a block failed, an output
differed, the profile refused a block or a name it cleans up already existed), and 2 when the walk could not start
(a missing page or profile, an invalid profile, a missing profile value, or no shell to run the blocks in).

.EXAMPLE
./Invoke-Walkthrough.ps1 -Page ../../quickstart.md -Profile profiles/container.json -Set 'image=example/server:test,name=walk-quickstart,port=15830,studioport=15832'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Page,

    [Parameter(Mandatory = $true)]
    [Alias('Profile')]
    [string] $ProfilePath,

    [ValidateSet('bash', 'pwsh')]
    [string] $Shell = 'bash',

    [string] $From,

    [string] $To,

    [string[]] $Set = @(),

    [string] $Transcript,

    [ValidateRange(1, 86400)]
    [int] $TimeoutSeconds = 900,

    [switch] $KeepWorkDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:onWindows = [System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT
$script:utf8 = New-Object System.Text.UTF8Encoding($false)
# Windows PowerShell 5.1 reads a script without a byte order mark in the ANSI code page, so the blocks and wrappers
# it runs carry one.
$script:utf8Bom = New-Object System.Text.UTF8Encoding($true)
$script:transcriptWriter = $null
# Transcripts read the same on every host, whatever its culture.
$invariant = [System.Globalization.CultureInfo]::InvariantCulture
$script:problems = New-Object System.Collections.Generic.List[string]

$languagesOfShell = @{
    bash = @('bash', 'sh', 'shell')
    pwsh = @('powershell', 'pwsh', 'ps1', 'ps')
}
$otherShell = @{ bash = 'pwsh'; pwsh = 'bash' }
$profileKeys = @('description', 'parameters', 'substitutions', 'environment', 'refuse', 'retries', 'cleanup')
$cleanupKinds = @('Containers', 'Volumes', 'Networks')

# The characters of a name, an image reference or an address. A substitution's find that begins or ends with one
# matches only where the page has none next to it, so "--name mnemic" never changes "--name mnemic-replica" and
# "ghcr.io/mnemic/mnemic:1" never changes the tag 1.0 or 10.
$nameCharacter = '[A-Za-z0-9_.-]'

# The environment variable that marks every process a block starts on Linux, so the walker finds the ones a block
# leaves running in /proc, also when they have left the block's process tree. The wrappers never carry it from one
# block to the next, and no wrapper variable shares its name, since a shell variable of that name would replace it in
# every program the block runs.
$blockMarkerName = '__walk_marker'

# On Windows a block's shell starts suspended inside a job object of its own and runs only once it belongs to the job.
# Every process started under it then belongs to the job too, including the processes of Git Bash, which leave the
# Windows process tree, and terminating the job stops them all. The job allows no breakaway, which Cygwin and MSYS2
# would otherwise take, and closes with the walker, so a walker that is itself stopped leaves no process behind. The
# shell inherits its three standard handles and no other handle of the walker's.
#
# The Win32 functions are defined in a dynamic assembly rather than compiled with Add-Type, which needs a compiler and
# reference assemblies that not every PowerShell has, and their structures are laid out in unmanaged memory by offset.
$win32Functions = @(
    @{ Name = 'CreateJobObjectW'; Returns = [IntPtr]; Takes = @([IntPtr], [string]) },
    @{ Name = 'SetInformationJobObject'; Returns = [bool]; Takes = @([IntPtr], [int], [IntPtr], [int]) },
    @{ Name = 'QueryInformationJobObject'; Returns = [bool]; Takes = @([IntPtr], [int], [IntPtr], [int], [IntPtr]) },
    @{ Name = 'AssignProcessToJobObject'; Returns = [bool]; Takes = @([IntPtr], [IntPtr]) },
    @{ Name = 'TerminateJobObject'; Returns = [bool]; Takes = @([IntPtr], [uint32]) },
    @{ Name = 'CreateFileW'; Returns = [IntPtr]; Takes = @([string], [uint32], [uint32], [IntPtr], [uint32], [uint32], [IntPtr]) },
    @{ Name = 'InitializeProcThreadAttributeList'; Returns = [bool]; Takes = @([IntPtr], [int], [int], [IntPtr]) },
    @{ Name = 'UpdateProcThreadAttribute'; Returns = [bool]; Takes = @([IntPtr], [uint32], [IntPtr], [IntPtr], [IntPtr], [IntPtr], [IntPtr]) },
    @{ Name = 'DeleteProcThreadAttributeList'; Returns = [void]; Takes = @([IntPtr]) },
    @{ Name = 'CreateProcessW'; Returns = [bool]; Takes = @([string], [IntPtr], [IntPtr], [IntPtr], [bool], [uint32], [IntPtr], [string], [IntPtr], [IntPtr]) },
    @{ Name = 'ResumeThread'; Returns = [uint32]; Takes = @([IntPtr]) },
    @{ Name = 'TerminateProcess'; Returns = [bool]; Takes = @([IntPtr], [uint32]) },
    @{ Name = 'WaitForSingleObject'; Returns = [uint32]; Takes = @([IntPtr], [uint32]) },
    @{ Name = 'GetExitCodeProcess'; Returns = [bool]; Takes = @([IntPtr], [IntPtr]) },
    @{ Name = 'CloseHandle'; Returns = [bool]; Takes = @([IntPtr]) }
)

function Initialize-Win32 {
    if($null -ne ('MnemicWalkthrough.Win32' -as [type])) {
        return
    }
    $assemblyName = New-Object System.Reflection.AssemblyName('MnemicWalkthrough.Win32')
    $assembly = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($assemblyName, [System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module = $assembly.DefineDynamicModule('MnemicWalkthrough.Win32')
    $type = $module.DefineType('MnemicWalkthrough.Win32', [System.Reflection.TypeAttributes]'Public, Class, Abstract, Sealed')
    $import = [System.Runtime.InteropServices.DllImportAttribute]
    $fields = [System.Reflection.FieldInfo[]]@($import.GetField('SetLastError'), $import.GetField('CharSet'))
    $values = [object[]]@($true, [System.Runtime.InteropServices.CharSet]::Unicode)
    foreach($function in $win32Functions) {
        $method = $type.DefineMethod($function.Name, [System.Reflection.MethodAttributes]'Public, Static, PinvokeImpl', $function.Returns, [type[]]$function.Takes)
        $method.SetCustomAttribute((New-Object System.Reflection.Emit.CustomAttributeBuilder($import.GetConstructor(@([string])), [object[]]@('kernel32.dll'), $fields, $values)))
    }
    $null = $type.CreateType()
}

function New-Win32Failure {
    param([string] $What)

    $code = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    "${What} failed: $((New-Object System.ComponentModel.Win32Exception($code)).Message)"
}

function New-ZeroedMemory {
    param([int] $Size, [System.Collections.Generic.List[IntPtr]] $Owned)

    $pointer = [System.Runtime.InteropServices.Marshal]::AllocHGlobal($Size)
    $Owned.Add($pointer)
    [System.Runtime.InteropServices.Marshal]::Copy((New-Object byte[] $Size), 0, $pointer, $Size)
    $pointer
}

# A path in its extended-length form, which Win32 opens beyond MAX_PATH.
function ConvertTo-ExtendedLengthPath {
    param([string] $Path)

    if($Path.StartsWith('\\?\')) {
        return $Path
    }
    if($Path.StartsWith('\\')) {
        return '\\?\UNC\' + $Path.Substring(2)
    }
    '\\?\' + $Path
}

function Start-BlockJob {
    param([string] $Application, [string] $CommandLine, [string] $Directory, [string] $InputPath, [string] $OutputPath, [string] $ErrorPath)

    $win32 = [MnemicWalkthrough.Win32]
    $marshal = [System.Runtime.InteropServices.Marshal]
    $pointer = [IntPtr]::Size
    $invalid = New-Object IntPtr(-1)
    $owned = New-Object 'System.Collections.Generic.List[IntPtr]'
    $handles = New-Object 'System.Collections.Generic.List[IntPtr]'
    $attributeList = [IntPtr]::Zero
    $process = [IntPtr]::Zero
    $thread = [IntPtr]::Zero
    $job = $win32::CreateJobObjectW([IntPtr]::Zero, $null)
    if($job -eq [IntPtr]::Zero) {
        throw (New-Win32Failure 'CreateJobObject')
    }
    try {
        # JOBOBJECT_EXTENDED_LIMIT_INFORMATION, with JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE in its LimitFlags.
        $limitsSize = 112
        if($pointer -eq 8) {
            $limitsSize = 144
        }
        $limits = New-ZeroedMemory $limitsSize $owned
        $marshal::WriteInt32($limits, 16, 0x2000)
        if(-not $win32::SetInformationJobObject($job, 9, $limits, $limitsSize)) {
            throw (New-Win32Failure 'SetInformationJobObject')
        }
        # SECURITY_ATTRIBUTES that make the three standard handles inheritable.
        $security = New-ZeroedMemory (3 * $pointer) $owned
        $marshal::WriteInt32($security, 0, 3 * $pointer)
        $marshal::WriteInt32($security, 2 * $pointer, 1)
        $files = @(
            @{ Path = $InputPath; Access = [uint32]2147483648; Disposition = [uint32]3 },
            @{ Path = $OutputPath; Access = [uint32]1073741824; Disposition = [uint32]2 },
            @{ Path = $ErrorPath; Access = [uint32]1073741824; Disposition = [uint32]2 }
        )
        foreach($file in $files) {
            $handle = $win32::CreateFileW((ConvertTo-ExtendedLengthPath $file.Path), $file.Access, [uint32]7, $security, $file.Disposition, [uint32]0x80, [IntPtr]::Zero)
            if($handle -eq $invalid) {
                throw (New-Win32Failure "Opening $($file.Path)")
            }
            $handles.Add($handle)
        }
        # PROC_THREAD_ATTRIBUTE_HANDLE_LIST, so the shell inherits these three handles alone.
        $handleList = New-ZeroedMemory (3 * $pointer) $owned
        for($index = 0; $index -lt 3; $index++) {
            $marshal::WriteIntPtr($handleList, $index * $pointer, $handles[$index])
        }
        $listSize = New-ZeroedMemory $pointer $owned
        $null = $win32::InitializeProcThreadAttributeList([IntPtr]::Zero, 1, 0, $listSize)
        $attributeList = $marshal::AllocHGlobal($marshal::ReadIntPtr($listSize))
        if(-not $win32::InitializeProcThreadAttributeList($attributeList, 1, 0, $listSize)) {
            $marshal::FreeHGlobal($attributeList)
            $attributeList = [IntPtr]::Zero
            throw (New-Win32Failure 'InitializeProcThreadAttributeList')
        }
        if(-not $win32::UpdateProcThreadAttribute($attributeList, [uint32]0, (New-Object IntPtr(0x20002)), $handleList, (New-Object IntPtr(3 * $pointer)), [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw (New-Win32Failure 'UpdateProcThreadAttribute')
        }
        # STARTUPINFOEXW: cb, dwFlags = STARTF_USESTDHANDLES, the three handles and the attribute list.
        $reserved2 = [int]([Math]::Ceiling((4 * $pointer + 36) / $pointer) * $pointer)
        $startupSize = $reserved2 + 4 * $pointer
        $startup = New-ZeroedMemory ($startupSize + $pointer) $owned
        $marshal::WriteInt32($startup, 0, $startupSize + $pointer)
        $marshal::WriteInt32($startup, 4 * $pointer + 28, 0x100)
        for($index = 0; $index -lt 3; $index++) {
            $marshal::WriteIntPtr($startup, $reserved2 + ($index + 1) * $pointer, $handles[$index])
        }
        $marshal::WriteIntPtr($startup, $startupSize, $attributeList)
        $information = New-ZeroedMemory (2 * $pointer + 8) $owned
        $command = $marshal::StringToHGlobalUni($CommandLine)
        $owned.Add($command)
        # CREATE_SUSPENDED, CREATE_UNICODE_ENVIRONMENT and EXTENDED_STARTUPINFO_PRESENT.
        if(-not $win32::CreateProcessW($Application, $command, [IntPtr]::Zero, [IntPtr]::Zero, $true, [uint32]0x80404, [IntPtr]::Zero, $Directory, $startup, $information)) {
            throw (New-Win32Failure "Starting $Application")
        }
        $process = $marshal::ReadIntPtr($information, 0)
        $thread = $marshal::ReadIntPtr($information, $pointer)
        if(-not $win32::AssignProcessToJobObject($job, $process)) {
            throw (New-Win32Failure 'AssignProcessToJobObject')
        }
        if($win32::ResumeThread($thread) -eq [uint32]::MaxValue) {
            throw (New-Win32Failure 'ResumeThread')
        }
        $started = [pscustomobject]@{ Job = $job; Process = $process }
        $job = [IntPtr]::Zero
        $process = [IntPtr]::Zero
        $started
    } finally {
        foreach($handle in $handles) {
            $null = $win32::CloseHandle($handle)
        }
        if($attributeList -ne [IntPtr]::Zero) {
            $win32::DeleteProcThreadAttributeList($attributeList)
            $marshal::FreeHGlobal($attributeList)
        }
        foreach($memory in $owned) {
            $marshal::FreeHGlobal($memory)
        }
        if($thread -ne [IntPtr]::Zero) {
            $null = $win32::CloseHandle($thread)
        }
        # A shell that started but failed to join the job or to resume is ended, never left suspended.
        if($process -ne [IntPtr]::Zero) {
            $null = $win32::TerminateProcess($process, [uint32]1)
            $null = $win32::CloseHandle($process)
        }
        if($job -ne [IntPtr]::Zero) {
            $null = $win32::CloseHandle($job)
        }
    }
}

function Wait-BlockJob {
    param($Job, [int] $Milliseconds)

    [MnemicWalkthrough.Win32]::WaitForSingleObject($Job.Process, [uint32]$Milliseconds) -eq 0
}

function Get-BlockJobExitCode {
    param($Job)

    $code = [System.Runtime.InteropServices.Marshal]::AllocHGlobal(4)
    try {
        if(-not [MnemicWalkthrough.Win32]::GetExitCodeProcess($Job.Process, $code)) {
            throw (New-Win32Failure 'GetExitCodeProcess')
        }
        [System.Runtime.InteropServices.Marshal]::ReadInt32($code)
    } finally {
        [System.Runtime.InteropServices.Marshal]::FreeHGlobal($code)
    }
}

# The identifiers of the processes in the job that have not ended, from JOBOBJECT_BASIC_PROCESS_ID_LIST.
function Get-BlockJobProcessIds {
    param($Job)

    $marshal = [System.Runtime.InteropServices.Marshal]
    $capacity = 64
    while($true) {
        $size = 8 + [IntPtr]::Size * $capacity
        $buffer = $marshal::AllocHGlobal($size)
        try {
            if(-not [MnemicWalkthrough.Win32]::QueryInformationJobObject($Job.Job, 3, $buffer, $size, [IntPtr]::Zero)) {
                $code = $marshal::GetLastWin32Error()
                if($code -eq 234) {
                    $capacity *= 4
                    continue
                }
                throw "QueryInformationJobObject failed: $((New-Object System.ComponentModel.Win32Exception($code)).Message)"
            }
            $assigned = $marshal::ReadInt32($buffer, 0)
            $listed = $marshal::ReadInt32($buffer, 4)
            if($listed -lt $assigned) {
                $capacity = 2 * $assigned
                continue
            }
            $ids = New-Object int[] $listed
            for($index = 0; $index -lt $listed; $index++) {
                $ids[$index] = [int]$marshal::ReadIntPtr($buffer, 8 + $index * [IntPtr]::Size).ToInt64()
            }
            return , $ids
        } finally {
            $marshal::FreeHGlobal($buffer)
        }
    }
}

# The count of the job's processes that have not ended, from JOBOBJECT_BASIC_ACCOUNTING_INFORMATION.
function Get-BlockJobActiveCount {
    param($Job)

    $buffer = [System.Runtime.InteropServices.Marshal]::AllocHGlobal(48)
    try {
        if(-not [MnemicWalkthrough.Win32]::QueryInformationJobObject($Job.Job, 1, $buffer, 48, [IntPtr]::Zero)) {
            throw (New-Win32Failure 'QueryInformationJobObject')
        }
        [System.Runtime.InteropServices.Marshal]::ReadInt32($buffer, 40)
    } finally {
        [System.Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)
    }
}

# Ends every process in the job and waits until none is left, so every file they held is closed. Returns false when a
# process is still there after the given time.
function Stop-BlockJob {
    param($Job, [int] $Milliseconds)

    if((Get-BlockJobActiveCount $Job) -eq 0) {
        return $true
    }
    if(-not [MnemicWalkthrough.Win32]::TerminateJobObject($Job.Job, [uint32]1)) {
        throw (New-Win32Failure 'TerminateJobObject')
    }
    $deadline = [DateTime]::UtcNow.AddMilliseconds($Milliseconds)
    while((Get-BlockJobActiveCount $Job) -gt 0) {
        if([DateTime]::UtcNow -gt $deadline) {
            return $false
        }
        Start-Sleep -Milliseconds 20
    }
    $true
}

function Close-BlockJob {
    param($Job)

    $null = [MnemicWalkthrough.Win32]::CloseHandle($Job.Process)
    $null = [MnemicWalkthrough.Win32]::CloseHandle($Job.Job)
}

# The placeholders of an output block, as the output grammar in .tooling/STYLE.md writes them for every harness that
# compares one. A digit is [0-9], since .NET's \d also matches the digits of other scripts.
$placeholderPatterns = [ordered]@{
    '<uuid>' = '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
    '<instant>' = '[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:[.,][0-9]+)?)?(?: ?(?:Z|UTC|[+-][0-9]{2}(?::?[0-9]{2})?))*(?:\[[^\]]+\])?'
    '<n>' = '-?[0-9]+(?:\.[0-9]+)?'
    '<hex>' = '[0-9A-Fa-f]+'
    '<fingerprint>' = '[0-9A-Fa-f]{64}'
}

function Write-Transcript {
    param([AllowEmptyString()] [string] $Text = '')

    if($null -ne $script:transcriptWriter) {
        $script:transcriptWriter.WriteLine($Text)
    }
    Write-Host $Text
}

# A control character other than a tab, or a line or paragraph separator: a character that would hide or break a line
# where a reader looks at the transcript.
$invisibleCharacter = New-Object System.Text.RegularExpressions.Regex('[\x00-\x08\x0A-\x1F\x7F-\x9F\u2028\u2029]')

# A line of a page or of what a block printed as the transcript shows it: each invisible character by its code point,
# such as <U+000D> for a carriage return, so the line reads as the walk compared it.
function ConvertTo-VisibleLine {
    param([AllowEmptyString()] [string] $Line)

    $invisibleCharacter.Replace($Line, [System.Text.RegularExpressions.MatchEvaluator] {
            param($match)
            '<U+{0:X4}>' -f [int]$match.Value[0]
        })
}

function Write-IndentedLines {
    param([string[]] $Lines, [string] $Prefix = '    ')

    foreach($line in $Lines) {
        Write-Transcript ($Prefix + (ConvertTo-VisibleLine $line))
    }
}

function Add-Problem {
    param([string] $Text)

    $script:problems.Add($Text)
    Write-Transcript $Text
}

function Resolve-FullPath {
    param([string] $Path)

    $base = (Get-Location).ProviderPath
    [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($base, $Path))
}

# A page is named by its path inside its repository, so page:line reads the same from any directory.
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

# The one line rule of the walk, the output grammar's in .tooling/STYLE.md, by which it reads a page, what a block
# printed and every other text it shows: a line ends at a line feed, and a carriage return before one is dropped. A
# carriage return anywhere else stays part of its line, as in every guide harness.
function Split-TextLines {
    param([AllowEmptyString()] [string] $Text)

    $Text.Replace("`r`n", "`n").Split([char]"`n")
}

function Join-ScriptLines {
    param([string[]] $Lines)

    ($Lines -join "`n") + "`n"
}

# ConvertTo-CommandLineArgument quotes one argument so that CommandLineToArgvW and the C runtime read it back unchanged.
Import-Module (Join-Path $PSScriptRoot 'CommandLine.psm1') -Force

# Runs a short command of the walker's own (docker for the cleanup, the shell for its version) and returns its exit
# code and both streams.
function Invoke-NativeCommand {
    param([string] $FilePath, [string[]] $Arguments = @())

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = (@($Arguments | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join ' ')
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $startInfo.StandardOutputEncoding = $script:utf8
    $startInfo.StandardErrorEncoding = $script:utf8
    $process = [System.Diagnostics.Process]::Start($startInfo)
    $process.StandardInput.Close()
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    if(-not $process.WaitForExit(300000)) {
        Stop-ProcessTree $process
        throw "$FilePath $($startInfo.Arguments) did not finish within 300 s."
    }
    $process.WaitForExit()
    [pscustomobject]@{
        ExitCode = $process.ExitCode
        Stdout = $stdout.Result
        Stderr = $stderr.Result
    }
}

function Stop-ProcessTree {
    param([System.Diagnostics.Process] $Process)

    if($Process.HasExited) {
        return
    }
    if($script:onWindows) {
        $null = Invoke-NativeCommand 'taskkill.exe' @('/PID', [string]$Process.Id, '/T', '/F')
        return
    }
    try {
        $Process.Kill($true)
    } catch {
        $Process.Kill()
    }
}

function Get-HeadingSlug {
    param([string] $Text)

    $slug = $Text.Trim().ToLowerInvariant()
    $slug = [regex]::Replace($slug, '[^\p{L}\p{Mn}\p{Nd}\p{Pc} -]', '')
    $slug.Replace(' ', '-')
}

function Read-FenceInfo {
    param([string] $Info)

    $language = ''
    $rest = $Info
    if($Info -match '^([^\s{]+)\s*(.*)$') {
        $language = $Matches[1].ToLowerInvariant()
        $rest = $Matches[2]
    }
    $attributes = @{}
    $flags = New-Object System.Collections.Generic.List[string]
    $pattern = '(?<key>[A-Za-z][\w-]*)=(?:"(?<value>[^"]*)"|''(?<value>[^'']*)''|(?<value>\S+))|(?<flag>[A-Za-z][\w-]*)'
    foreach($match in [regex]::Matches($rest, $pattern)) {
        if($match.Groups['key'].Success) {
            $attributes[$match.Groups['key'].Value] = $match.Groups['value'].Value
        } else {
            $flags.Add($match.Groups['flag'].Value)
        }
    }
    $title = $null
    if($attributes.ContainsKey('title')) {
        $title = $attributes['title']
    }
    [pscustomobject]@{
        Language = $language
        Title = $title
        NoRun = $flags.Contains('no-run')
    }
}

# Splits a page into headings, paragraphs and fenced blocks, each with its 1-based line. A fence may be indented, as
# inside a list item, and its content loses that indentation.
function Read-PageItems {
    param([string[]] $Lines, [string] $DisplayPath)

    $items = New-Object System.Collections.Generic.List[object]
    $openingFence = '^(?<indent>\s*)(?<marker>`{3,}|~{3,})(?<info>.*)$'
    $heading = '^\s{0,3}(?<level>#{1,6})\s+(?<text>.*?)\s*$'
    $index = 0
    while($index -lt $Lines.Length) {
        $line = $Lines[$index]
        if($line -match $openingFence -and -not ($Matches['marker'][0] -eq [char]'`' -and $Matches['info'].Contains('`'))) {
            $indent = $Matches['indent'].Length
            $marker = $Matches['marker']
            $info = Read-FenceInfo $Matches['info'].Trim()
            $start = $index
            $content = New-Object System.Collections.Generic.List[string]
            $closed = $false
            $index++
            while($index -lt $Lines.Length) {
                $inner = $Lines[$index]
                if($inner -match '^\s*(?<close>`{3,}|~{3,})\s*$' -and $Matches['close'][0] -eq $marker[0] -and $Matches['close'].Length -ge $marker.Length) {
                    $closed = $true
                    break
                }
                $removable = 0
                while($removable -lt $indent -and $removable -lt $inner.Length -and $inner[$removable] -eq [char]' ') {
                    $removable++
                }
                $content.Add($inner.Substring($removable))
                $index++
            }
            if(-not $closed) {
                throw "${DisplayPath}:$($start + 1): the block opened here is never closed"
            }
            $items.Add([pscustomobject]@{
                Kind = 'Fence'
                Line = $start + 1
                ContentLine = $start + 2
                EndLine = $index + 1
                Language = $info.Language
                Title = $info.Title
                NoRun = $info.NoRun
                Content = $content.ToArray()
            })
            $index++
            continue
        }
        if($line.Trim().Length -eq 0) {
            $index++
            continue
        }
        if($line -match $heading) {
            $text = $Matches['text'] -replace '\s+#+$', ''
            $items.Add([pscustomobject]@{
                Kind = 'Heading'
                Line = $index + 1
                Level = $Matches['level'].Length
                Text = $text
                Slug = Get-HeadingSlug $text
            })
            $index++
            continue
        }
        $start = $index
        $paragraph = New-Object System.Collections.Generic.List[string]
        while($index -lt $Lines.Length -and $Lines[$index].Trim().Length -gt 0 -and $Lines[$index] -notmatch $openingFence -and $Lines[$index] -notmatch $heading) {
            $paragraph.Add($Lines[$index])
            $index++
        }
        $items.Add([pscustomobject]@{
            Kind = 'Paragraph'
            Line = $start + 1
            Text = ($paragraph.ToArray() -join ' ').Trim()
        })
    }
    , $items.ToArray()
}

function Test-HeadingName {
    param($Item, [string] $Name)

    $wanted = $Name.Trim()
    $Item.Text -ceq $wanted -or $Item.Text.Replace('`', '') -ceq $wanted -or $Item.Slug -ceq $wanted
}

# The strings of a JSON array, returned as one string[] so that an assignment keeps an array of one. A caller assigns
# the result before it pipes it: piped straight on, the whole array reaches the next command as one item.
function Get-StringArray {
    param($Value, [string] $What)

    $result = New-Object System.Collections.Generic.List[string]
    foreach($entry in @($Value)) {
        if($entry -isnot [string] -or $entry.Length -eq 0) {
            throw "$What must hold only non-empty strings."
        }
        $result.Add($entry)
    }
    , $result.ToArray()
}

function Assert-OnlyKeys {
    param($Object, [string[]] $Allowed, [string] $What)

    if($Object -isnot [System.Management.Automation.PSCustomObject]) {
        throw "$What must be a JSON object."
    }
    # The properties one by one: Set-StrictMode Latest refuses .Properties.Name on an object without properties in
    # Windows PowerShell 5.1, as an empty "cleanup": {} is.
    foreach($property in $Object.PSObject.Properties) {
        if($Allowed -cnotcontains $property.Name) {
            throw "$What has the key '$($property.Name)', which is not one of: $($Allowed -join ', ')."
        }
    }
}

function Get-OptionalProperty {
    param($Object, [string] $Name)

    $property = $Object.PSObject.Properties[$Name]
    if($null -eq $property) {
        return $null
    }
    $property.Value
}

# Reads a profile and fills its {{name}} parameters. Every key, parameter and value is checked, so a misspelt key or a
# missing value stops the walk before it starts.
function Read-WalkProfile {
    param([string] $Path, [hashtable] $Values)

    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "The profile $Path does not exist."
    }
    $json = [System.IO.File]::ReadAllText($Path, $script:utf8)
    try {
        $document = $json | ConvertFrom-Json
    } catch {
        throw "The profile $Path is not valid JSON: $($_.Exception.Message)"
    }
    Assert-OnlyKeys $document $profileKeys 'The profile'
    $description = Get-OptionalProperty $document 'description'
    if($description -isnot [string] -or $description.Trim().Length -eq 0) {
        throw 'The profile needs a description: one sentence saying what the walk departs from and why.'
    }

    $parameters = @()
    $declared = Get-OptionalProperty $document 'parameters'
    if($null -ne $declared) {
        $parameters = Get-StringArray $declared 'The profile''s parameters'
    }
    foreach($name in $parameters) {
        if($name -notmatch '^[A-Za-z][A-Za-z0-9_-]*$') {
            throw "The profile parameter '$name' is not a name of letters, digits, '_' and '-'."
        }
        if(-not $Values.ContainsKey($name)) {
            throw "The profile needs a value for '$name': pass -Set '$name=<value>'."
        }
    }
    foreach($name in $Values.Keys) {
        if($parameters -cnotcontains $name) {
            throw "-Set gives '$name', which the profile does not declare among its parameters."
        }
    }
    $expand = {
        param([string] $Text, [bool] $AsPattern)

        foreach($name in $parameters) {
            $value = [string]$Values[$name]
            if($AsPattern) {
                $value = [regex]::Escape($value)
            }
            $Text = $Text.Replace('{{' + $name + '}}', $value)
        }
        if($Text.Contains('{{') -or $Text.Contains('}}')) {
            throw "The profile text '$Text' names a parameter the profile does not declare."
        }
        $Text
    }

    $substitutions = New-Object System.Collections.Generic.List[object]
    foreach($entry in @(Get-OptionalProperty $document 'substitutions')) {
        if($null -eq $entry) {
            continue
        }
        Assert-OnlyKeys $entry @('find', 'replace') 'A substitution'
        $find = Get-OptionalProperty $entry 'find'
        $replace = Get-OptionalProperty $entry 'replace'
        if($find -isnot [string] -or $find.Length -eq 0 -or $replace -isnot [string]) {
            throw 'A substitution needs a non-empty "find" string and a "replace" string.'
        }
        $find = & $expand $find $false
        $replace = & $expand $replace $false
        if($find.Contains("`n") -or $replace.Contains("`n")) {
            throw "The substitution of '$find' holds a line break; a substitution changes text within a line."
        }
        foreach($existing in $substitutions) {
            if($existing.Find -ceq $find) {
                throw "The profile substitutes '$find' twice."
            }
        }
        $pattern = [regex]::Escape($find)
        if($find.Substring(0, 1) -match $nameCharacter) {
            $pattern = "(?<!$nameCharacter)" + $pattern
        }
        if($find.Substring($find.Length - 1) -match $nameCharacter) {
            $pattern = $pattern + "(?!$nameCharacter)"
        }
        $substitutions.Add([pscustomobject]@{ Find = $find; Replace = $replace; Pattern = $pattern })
    }
    # One expression holds every find in list order. The leftmost match wins, and of the finds that match at one place
    # the one listed first, and the scan resumes after the text it replaced, so no find ever matches another's
    # replacement.
    $substitutionRegex = $null
    if($substitutions.Count -gt 0) {
        $alternatives = for($index = 0; $index -lt $substitutions.Count; $index++) {
            "(?<s$index>$($substitutions[$index].Pattern))"
        }
        $substitutionRegex = New-Object System.Text.RegularExpressions.Regex(($alternatives -join '|'), [System.Text.RegularExpressions.RegexOptions]::ExplicitCapture)
    }

    $environment = [ordered]@{}
    $environmentObject = Get-OptionalProperty $document 'environment'
    if($null -ne $environmentObject) {
        if($environmentObject -isnot [System.Management.Automation.PSCustomObject]) {
            throw 'The profile''s environment must be a JSON object of names and string values.'
        }
        foreach($property in $environmentObject.PSObject.Properties) {
            if($property.Value -isnot [string]) {
                throw "The environment variable $($property.Name) needs a string value."
            }
            $environment[$property.Name] = & $expand $property.Value $false
        }
    }

    $refusals = New-Object System.Collections.Generic.List[object]
    foreach($entry in @(Get-OptionalProperty $document 'refuse')) {
        if($null -eq $entry) {
            continue
        }
        Assert-OnlyKeys $entry @('pattern', 'reason') 'A refusal'
        $pattern = Get-OptionalProperty $entry 'pattern'
        $reason = Get-OptionalProperty $entry 'reason'
        if($pattern -isnot [string] -or $pattern.Length -eq 0 -or $reason -isnot [string] -or $reason.Length -eq 0) {
            throw 'A refusal needs a "pattern" (a .NET regular expression) and a "reason".'
        }
        $pattern = & $expand $pattern $true
        try {
            $regex = New-Object System.Text.RegularExpressions.Regex($pattern)
        } catch {
            throw "The refusal pattern '$pattern' is not a valid regular expression: $($_.Exception.Message)"
        }
        $refusals.Add([pscustomobject]@{ Pattern = $pattern; Regex = $regex; Reason = (& $expand $reason $false) })
    }

    $retries = New-Object System.Collections.Generic.List[object]
    foreach($entry in @(Get-OptionalProperty $document 'retries')) {
        if($null -eq $entry) {
            continue
        }
        Assert-OnlyKeys $entry @('contains', 'forSeconds', 'everySeconds') 'A retry'
        $contains = Get-OptionalProperty $entry 'contains'
        $forSeconds = Get-OptionalProperty $entry 'forSeconds'
        $everySeconds = Get-OptionalProperty $entry 'everySeconds'
        if($null -eq $everySeconds) {
            $everySeconds = 1
        }
        if($contains -isnot [string] -or $contains.Length -eq 0) {
            throw 'A retry needs "contains", the text a block holds for the retry to apply to it.'
        }
        if(-not ($forSeconds -is [int] -or $forSeconds -is [long]) -or $forSeconds -lt 1 -or $forSeconds -gt 3600) {
            throw "The retry of blocks containing '$contains' needs forSeconds, a whole number from 1 to 3600."
        }
        if(-not ($everySeconds -is [int] -or $everySeconds -is [long]) -or $everySeconds -lt 1 -or $everySeconds -gt $forSeconds) {
            throw "The retry of blocks containing '$contains' needs everySeconds, a whole number from 1 to forSeconds."
        }
        $retries.Add([pscustomobject]@{
            Contains = (& $expand $contains $false)
            ForSeconds = [int]$forSeconds
            EverySeconds = [int]$everySeconds
        })
    }

    $cleanup = [pscustomobject]@{ Containers = @(); Volumes = @(); Networks = @(); Labels = @() }
    $cleanupObject = Get-OptionalProperty $document 'cleanup'
    if($null -ne $cleanupObject) {
        Assert-OnlyKeys $cleanupObject @('containers', 'volumes', 'networks', 'labels') 'The cleanup'
        foreach($kind in @('containers', 'volumes', 'networks')) {
            $names = @()
            $listed = Get-OptionalProperty $cleanupObject $kind
            if($null -ne $listed) {
                $listedNames = Get-StringArray $listed "The cleanup's $kind"
                $names = @($listedNames | ForEach-Object { & $expand $_ $false })
            }
            foreach($name in $names) {
                if($name -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') {
                    throw "The cleanup name '$name' is not a Docker object name."
                }
            }
            $property = (Get-Culture).TextInfo.ToTitleCase($kind)
            $cleanup.$property = $names
        }
        $labels = @()
        $listed = Get-OptionalProperty $cleanupObject 'labels'
        if($null -ne $listed) {
            $listedLabels = Get-StringArray $listed "The cleanup's labels"
            $labels = @($listedLabels | ForEach-Object { & $expand $_ $false })
        }
        foreach($label in $labels) {
            if($label -notmatch '^[A-Za-z0-9][A-Za-z0-9_./-]*=[A-Za-z0-9][A-Za-z0-9_.-]*$') {
                throw "The cleanup label '$label' is not a key=value Docker label."
            }
        }
        $cleanup.Labels = $labels
    }

    [pscustomobject]@{
        Description = $description.Trim()
        Parameters = $parameters
        Substitutions = $substitutions.ToArray()
        SubstitutionRegex = $substitutionRegex
        Environment = $environment
        Refusals = $refusals.ToArray()
        Retries = $retries.ToArray()
        Cleanup = $cleanup
    }
}

# Applies the profile's substitutions to the page's text in one pass and records, for each, how often and on which
# page lines it changed the text. Each find matches only the page's own text, never another's replacement, and where
# two match at one place the one listed first applies.
function Invoke-ProfileSubstitutions {
    param([string[]] $Lines, [int] $FirstLine)

    $text = $Lines -join "`n"
    if($null -eq $walkProfile.SubstitutionRegex) {
        return , $text.Split([char]"`n")
    }
    $builder = New-Object System.Text.StringBuilder
    $last = 0
    $lineIndex = 0
    foreach($match in $walkProfile.SubstitutionRegex.Matches($text)) {
        $index = 0
        while(-not $match.Groups["s$index"].Success) {
            $index++
        }
        for($position = $last; $position -lt $match.Index; $position++) {
            if($text[$position] -eq [char]"`n") {
                $lineIndex++
            }
        }
        $use = $script:substitutionUse[$index]
        $use.Changes = $use.Changes + 1
        [void]$use.Lines.Add($FirstLine + $lineIndex)
        [void]$builder.Append($text, $last, $match.Index - $last)
        [void]$builder.Append($walkProfile.Substitutions[$index].Replace)
        $last = $match.Index + $match.Length
    }
    [void]$builder.Append($text, $last, $text.Length - $last)
    , $builder.ToString().Split([char]"`n")
}

function ConvertTo-LinePattern {
    param([string] $Line)

    $pattern = [regex]::Escape($Line)
    foreach($placeholder in $placeholderPatterns.Keys) {
        $pattern = $pattern.Replace($placeholder, $placeholderPatterns[$placeholder])
    }
    New-Object System.Text.RegularExpressions.Regex('^' + $pattern + '$')
}

# Lines as the output grammar in .tooling/STYLE.md compares them: without the spaces and tabs at the end of each, and
# without the empty lines at the end. Every harness drops those; other white space at the end of a line, which the
# harnesses' languages trim differently, stays, so the walk refuses an output that ends a line with one.
function Get-ComparableLines {
    param([string[]] $Lines)

    $result = New-Object System.Collections.Generic.List[string]
    foreach($line in $Lines) {
        $result.Add($line.TrimEnd([char]' ', [char]"`t"))
    }
    while($result.Count -gt 0 -and $result[$result.Count - 1].Length -eq 0) {
        $result.RemoveAt($result.Count - 1)
    }
    , $result.ToArray()
}

# What a block printed, as the walk compares it and the transcript shows it. Like Get-ComparableLines, it returns the
# lines as one array, so a caller assigns it rather than wrapping it in @().
function Get-PrintedLines {
    param([AllowEmptyString()] [string] $Text)

    $lines = Get-ComparableLines (Split-TextLines $Text)
    , $lines
}

# Compares what a block printed with the lines the page shows, by the output grammar in .tooling/STYLE.md: the
# placeholders match inside a line, and a line that is exactly ... matches any number of lines, including none. Returns
# the index of the first expected line no reading can match, or the count of expected lines when the page shows fewer
# lines than the block printed, or -1 when the output matches.
function Compare-BlockOutput {
    param([string[]] $Expected, [AllowEmptyString()] [string] $Printed)

    $expectedLines = Get-ComparableLines $Expected
    $actualLines = Get-PrintedLines $Printed
    $m = $expectedLines.Length
    $n = $actualLines.Length
    $reach = New-Object 'bool[,]' ($m + 1), ($n + 1)
    $reach[0, 0] = $true
    $furthest = 0
    for($i = 0; $i -lt $m; $i++) {
        $wildcard = $expectedLines[$i] -ceq '...'
        $regex = $null
        if(-not $wildcard) {
            $regex = ConvertTo-LinePattern $expectedLines[$i]
        }
        for($j = 0; $j -le $n; $j++) {
            if(-not $reach[$i, $j]) {
                continue
            }
            if($wildcard) {
                for($k = $j; $k -le $n; $k++) {
                    $reach[($i + 1), $k] = $true
                }
                break
            }
            if($j -lt $n -and $regex.IsMatch($actualLines[$j])) {
                $reach[($i + 1), ($j + 1)] = $true
            }
        }
        for($j = 0; $j -le $n; $j++) {
            if($reach[($i + 1), $j]) {
                $furthest = $i + 1
                break
            }
        }
        if($furthest -le $i) {
            break
        }
    }
    if($reach[$m, $n]) {
        return -1
    }
    $furthest
}

function ConvertTo-BashPath {
    param([string] $Path)

    if($script:onWindows) {
        return $Path.Replace('\', '/')
    }
    $Path
}

function ConvertTo-SingleQuoted {
    param([string] $Text, [string] $Shell)

    if($Shell -eq 'bash') {
        return "'" + $Text.Replace("'", "'\''") + "'"
    }
    "'" + $Text.Replace("'", "''") + "'"
}

# The bash wrapper restores the shell state the previous block left, runs the block under strict mode with its lines
# numbered as the block's own, and saves the state again however the block ends. It keeps to bash 3.2.
$bashWrapperTemplate = @'
# Written by Invoke-Walkthrough.ps1: runs one block in the walk's shell state, as a reader's terminal keeps it.
__walk_state=@STATE@
__walk_block=@BLOCK@
__walk_line=0
__walk_source=
__walk_listed() {
    case "$2" in
        *$'\n'"$1"$'\n'*)
            return 0
            ;;
    esac
    return 1
}
if [ -f "$__walk_state/exported" ]
then
    __walk_kept=$'\n'"$(cat "$__walk_state/exported")"$'\n'
    for __walk_name in $(compgen -e)
    do
        case "$__walk_name" in
            __walk_*)
                continue
                ;;
        esac
        if ! __walk_listed "$__walk_name" "$__walk_kept"
        then
            unset "$__walk_name" 2>/dev/null || true
        fi
    done
fi
if [ -f "$__walk_state/variables.sh" ]
then
    . "$__walk_state/variables.sh" 2>/dev/null || true
fi
if ! cd "$(cat "$__walk_state/cwd")"
then
    echo "The walk cannot return to the folder the previous block left." >&2
    exit 1
fi
__walk_save() {
    __walk_status=$?
    set +e +u +o pipefail
    trap - ERR
    if command -v cygpath >/dev/null 2>&1
    then
        cygpath -m "$PWD" > "$__walk_state/cwd"
    else
        printf '%s\n' "$PWD" > "$__walk_state/cwd"
    fi
    __walk_exported=$'\n'"$(compgen -e)"$'\n'
    __walk_baseline=$'\n'"$(cat "$__walk_state/baseline")"$'\n'
    compgen -e > "$__walk_state/exported"
    {
        for __walk_name in $(compgen -e)
        do
            case "$__walk_name" in
                PWD|OLDPWD|SHLVL|_|__walk_*)
                    ;;
                *)
                    declare -p "$__walk_name" 2>/dev/null
                    ;;
            esac
        done
        for __walk_name in $(compgen -v)
        do
            case "$__walk_name" in
                BASH*|COMP_*|EPOCH*|FUNCNAME|GROUPS|HIST*|LINENO|PIPESTATUS|RANDOM|SECONDS|SRANDOM|_|__walk_*)
                    continue
                    ;;
            esac
            if __walk_listed "$__walk_name" "$__walk_exported" || __walk_listed "$__walk_name" "$__walk_baseline"
            then
                continue
            fi
            declare -p "$__walk_name" 2>/dev/null
        done
        for __walk_name in $(compgen -A function)
        do
            case "$__walk_name" in
                __walk_*)
                    ;;
                *)
                    declare -f "$__walk_name"
                    ;;
            esac
        done
    } > "$__walk_state/variables.sh"
    if [ "$__walk_source" != "$__walk_block" ]
    then
        __walk_line=0
    fi
    printf '%s\n%s\n' "$__walk_status" "$__walk_line" > "$__walk_state/exit"
}
trap __walk_save EXIT
trap '__walk_line=$LINENO; __walk_source=${BASH_SOURCE[0]:-}' ERR
set -Eeuo pipefail
. "$__walk_block"
'@

# The PowerShell wrapper does the same for a PowerShell block: it restores the location, the environment, the
# variables and the functions, runs the block with $ErrorActionPreference = 'Stop' (and, from PowerShell 7.3, a native
# command's failure as an error), and saves them again.
$pwshWrapperTemplate = @'
# Written by Invoke-Walkthrough.ps1: runs one block in the walk's shell state, as a reader's terminal keeps it.
$__walkState = @STATE@
$__walkBlock = @BLOCK@
$__walkVariableNames = @(Get-Variable -Scope Script | ForEach-Object { $_.Name })
$__walkFunctionNames = @(Get-ChildItem -Path Function: | ForEach-Object { $_.Name })
$__walkAutomatic = @('_', 'args', 'Error', 'ErrorActionPreference', 'foreach', 'input', 'LASTEXITCODE', 'Matches', 'MyInvocation', 'OutputEncoding', 'PSBoundParameters', 'PSCmdlet', 'PSCommandPath', 'PSItem', 'PSNativeCommandUseErrorActionPreference', 'PSScriptRoot', 'StackTrace', 'switch', 'this')
$__walkUtf8 = New-Object System.Text.UTF8Encoding($false)
try {
    [Console]::OutputEncoding = $__walkUtf8
} catch {
}
$OutputEncoding = $__walkUtf8
$ErrorActionPreference = 'Stop'
if($PSVersionTable.PSVersion -ge [version]'7.3') {
    $PSNativeCommandUseErrorActionPreference = $true
}
$__walkEnvironmentPath = Join-Path $__walkState 'environment.clixml'
if(Test-Path -LiteralPath $__walkEnvironmentPath) {
    $__walkSaved = @{}
    foreach($__walkEntry in @(Import-Clixml -LiteralPath $__walkEnvironmentPath)) {
        $__walkSaved[$__walkEntry.Name] = $__walkEntry.Value
    }
    foreach($__walkEntry in @(Get-ChildItem -Path Env:)) {
        if(-not $__walkSaved.ContainsKey($__walkEntry.Name) -and -not $__walkEntry.Name.StartsWith('__walk')) {
            [Environment]::SetEnvironmentVariable($__walkEntry.Name, $null)
        }
    }
    foreach($__walkName in @($__walkSaved.Keys)) {
        [Environment]::SetEnvironmentVariable($__walkName, $__walkSaved[$__walkName])
    }
}
$__walkVariablesPath = Join-Path $__walkState 'variables.clixml'
if(Test-Path -LiteralPath $__walkVariablesPath) {
    foreach($__walkEntry in @(Import-Clixml -LiteralPath $__walkVariablesPath)) {
        $__walkValue = $__walkEntry.Value
        # CliXml hands an array back as a list; the variable gets an array again, as the block before left it.
        if($null -ne $__walkValue -and $__walkValue.PSObject.TypeNames.Count -gt 0 -and $__walkValue.PSObject.TypeNames[0] -match '^Deserialized\.System\.[\w.]+\[\]$') {
            $__walkValue = [object[]]@($__walkValue)
        }
        try {
            Set-Variable -Name $__walkEntry.Name -Value $__walkValue -Scope Script
        } catch {
            [Console]::Error.WriteLine("The walk could not carry the variable $($__walkEntry.Name) into this block: $($_.Exception.Message)")
        }
    }
}
$__walkFunctionsPath = Join-Path $__walkState 'functions.ps1'
if(Test-Path -LiteralPath $__walkFunctionsPath) {
    . $__walkFunctionsPath
}
Set-Location -LiteralPath ([System.IO.File]::ReadAllText((Join-Path $__walkState 'cwd')).Trim())
$__walkStatus = 0
$__walkLine = 0
try {
    $global:LASTEXITCODE = 0
    . $__walkBlock
    if($null -ne $global:LASTEXITCODE -and $global:LASTEXITCODE -ne 0) {
        $__walkStatus = $global:LASTEXITCODE
    }
} catch {
    [Console]::Error.WriteLine(($_ | Out-String).TrimEnd())
    $__walkStatus = 1
    if($null -ne $global:LASTEXITCODE -and $global:LASTEXITCODE -ne 0) {
        $__walkStatus = $global:LASTEXITCODE
    }
    if($null -ne $_.InvocationInfo -and $_.InvocationInfo.ScriptName -eq $__walkBlock) {
        $__walkLine = $_.InvocationInfo.ScriptLineNumber
    }
} finally {
    $ErrorActionPreference = 'Continue'
    [System.IO.File]::WriteAllText((Join-Path $__walkState 'cwd'), (Get-Location).ProviderPath, $__walkUtf8)
    # Through the pipeline each entry is an object of its own, which Import-Clixml hands back one by one; an array
    # passed as -InputObject comes back as one list.
    Get-ChildItem -Path Env: | Where-Object { -not $_.Name.StartsWith('__walk') } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Value = $_.Value } } | Export-Clixml -LiteralPath $__walkEnvironmentPath
    $__walkVariables = New-Object System.Collections.Generic.List[object]
    foreach($__walkVariable in @(Get-Variable -Scope Script)) {
        if($__walkVariableNames -contains $__walkVariable.Name -or $__walkAutomatic -contains $__walkVariable.Name -or $__walkVariable.Name.StartsWith('__walk')) {
            continue
        }
        $__walkVariables.Add([pscustomobject]@{ Name = $__walkVariable.Name; Value = $__walkVariable.Value })
    }
    $__walkVariables | Export-Clixml -LiteralPath $__walkVariablesPath -Depth 4
    $__walkFunctions = New-Object System.Text.StringBuilder
    foreach($__walkFunction in @(Get-ChildItem -Path Function:)) {
        if($__walkFunctionNames -contains $__walkFunction.Name -or $__walkFunction.Name.StartsWith('__walk')) {
            continue
        }
        [void]$__walkFunctions.AppendLine(('function {0} {{' -f $__walkFunction.Name))
        [void]$__walkFunctions.AppendLine($__walkFunction.Definition)
        [void]$__walkFunctions.AppendLine('}')
    }
    [System.IO.File]::WriteAllText($__walkFunctionsPath, $__walkFunctions.ToString(), (New-Object System.Text.UTF8Encoding($true)))
    [System.IO.File]::WriteAllText((Join-Path $__walkState 'exit'), ("{0}`n{1}`n" -f $__walkStatus, $__walkLine), $__walkUtf8)
}
exit $__walkStatus
'@

function Find-ShellExecutable {
    param([string] $Shell)

    if($Shell -eq 'bash') {
        if(-not [string]::IsNullOrEmpty($env:MNEMIC_WALKTHROUGH_BASH)) {
            return $env:MNEMIC_WALKTHROUGH_BASH
        }
        if(-not $script:onWindows) {
            $bash = Get-Command -Name 'bash' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if($null -ne $bash) {
                return $bash.Source
            }
            throw 'No bash on the PATH.'
        }
        # On Windows the blocks run in Git Bash, never the WSL launcher in System32.
        $git = Get-Command -Name 'git' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if($null -ne $git) {
            $directory = [System.IO.Path]::GetDirectoryName($git.Source)
            for($depth = 0; $depth -lt 4 -and -not [string]::IsNullOrEmpty($directory); $depth++) {
                $candidate = Join-Path $directory 'bin\bash.exe'
                if(Test-Path -LiteralPath $candidate -PathType Leaf) {
                    return $candidate
                }
                $directory = [System.IO.Path]::GetDirectoryName($directory)
            }
        }
        throw 'No Git Bash found beside git on the PATH; set MNEMIC_WALKTHROUGH_BASH to its bash.exe.'
    }
    if(-not [string]::IsNullOrEmpty($env:MNEMIC_WALKTHROUGH_PWSH)) {
        return $env:MNEMIC_WALKTHROUGH_PWSH
    }
    $pwsh = Get-Command -Name 'pwsh' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if($null -ne $pwsh) {
        return $pwsh.Source
    }
    if($script:onWindows) {
        return (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
    }
    throw 'No pwsh on the PATH.'
}

function Get-DockerListing {
    param([string] $Kind, [string[]] $Filters = @())

    $arguments = switch($Kind) {
        'Containers' { @('ps', '--all') }
        'Volumes' { @('volume', 'ls') }
        'Networks' { @('network', 'ls') }
    }
    foreach($filter in $Filters) {
        $arguments += @('--filter', $filter)
    }
    $format = '{{.Name}}'
    if($Kind -eq 'Containers') {
        $format = '{{.Names}}'
    }
    $arguments += @('--format', $format)
    $result = Invoke-NativeCommand 'docker' $arguments
    if($result.ExitCode -ne 0) {
        throw "docker $($arguments -join ' ') failed: $($result.Stderr.Trim())"
    }
    @(Split-TextLines $result.Stdout | Where-Object { $_.Trim().Length -gt 0 } | ForEach-Object { $_.Trim() })
}

# The containers, volumes and networks the cleanup owns that exist now: each one the profile names, and each one that
# carries a label the profile names, such as the label docker compose gives everything of one project.
function Get-OwnedDockerObjects {
    $owned = @{}
    foreach($kind in $cleanupKinds) {
        $found = New-Object 'System.Collections.Generic.SortedSet[string]' ([System.StringComparer]::Ordinal)
        if($walkProfile.Cleanup.$kind.Length -gt 0) {
            $present = Get-DockerListing $kind
            foreach($name in $walkProfile.Cleanup.$kind) {
                if($present -ccontains $name) {
                    [void]$found.Add($name)
                }
            }
        }
        foreach($label in $walkProfile.Cleanup.Labels) {
            foreach($name in (Get-DockerListing $kind @("label=$label"))) {
                [void]$found.Add($name)
            }
        }
        $owned[$kind] = @($found)
    }
    $owned
}

function Get-CleanupNames {
    @($walkProfile.Cleanup.Containers) + @($walkProfile.Cleanup.Volumes) + @($walkProfile.Cleanup.Networks) + @($walkProfile.Cleanup.Labels)
}

function Write-CommandResult {
    param([string] $CommandLine, $Result)

    Write-Transcript "  `$ $CommandLine"
    $lines = Get-PrintedLines ($Result.Stdout + $Result.Stderr)
    foreach($line in $lines) {
        if($line.Length -gt 0) {
            Write-IndentedLines @($line)
        }
    }
}

# The cleanup trap: removes every container, volume and network the profile names, then lists what is left of them.
function Invoke-Cleanup {
    if(@(Get-CleanupNames).Length -eq 0) {
        return
    }
    Write-Transcript ''
    Write-Transcript 'Cleanup of every name and label the profile lists, whether the walk passed or failed:'
    try {
        $owned = Get-OwnedDockerObjects
        # A container goes first, with the anonymous volumes it made, then the volumes and networks it used.
        $removals = @(
            @{ Kind = 'Containers'; Noun = 'container'; Command = @('rm', '--force', '--volumes') },
            @{ Kind = 'Volumes'; Noun = 'volume'; Command = @('volume', 'rm', '--force') },
            @{ Kind = 'Networks'; Noun = 'network'; Command = @('network', 'rm') }
        )
        foreach($removal in $removals) {
            foreach($name in $walkProfile.Cleanup.($removal.Kind)) {
                if($owned[$removal.Kind] -cnotcontains $name) {
                    Write-Transcript "  $($removal.Noun) ${name}: not present"
                }
            }
            foreach($name in $owned[$removal.Kind]) {
                $arguments = $removal.Command + @($name)
                Write-CommandResult ('docker ' + ($arguments -join ' ')) (Invoke-NativeCommand 'docker' $arguments)
            }
        }
        $listings = @(
            @{ Kind = 'Containers'; Command = @('ps', '-a') },
            @{ Kind = 'Volumes'; Command = @('volume', 'ls') },
            @{ Kind = 'Networks'; Command = @('network', 'ls') }
        )
        foreach($listing in $listings) {
            $names = $walkProfile.Cleanup.($listing.Kind)
            if($names.Length -gt 0) {
                $arguments = $listing.Command
                foreach($name in $names) {
                    $arguments += @('--filter', ('name=^' + $name.Replace('.', '\.') + '$'))
                }
                Write-CommandResult ('docker ' + ($arguments -join ' ')) (Invoke-NativeCommand 'docker' $arguments)
            }
            # Docker joins filters of one key with or, and of two keys with and, so each label is listed on its own.
            foreach($label in $walkProfile.Cleanup.Labels) {
                $arguments = $listing.Command + @('--filter', "label=$label")
                Write-CommandResult ('docker ' + ($arguments -join ' ')) (Invoke-NativeCommand 'docker' $arguments)
            }
        }
        $after = Get-OwnedDockerObjects
        $left = New-Object System.Collections.Generic.List[string]
        foreach($kind in $cleanupKinds) {
            foreach($name in $after[$kind]) {
                $left.Add($name)
            }
        }
        if($left.Count -eq 0) {
            Write-Transcript 'Left behind: none'
        } else {
            Add-Problem ("Left behind: " + ($left -join ', '))
        }
    } catch {
        Add-Problem "The cleanup failed: $($_.Exception.Message)"
    }
}

function Write-StateFile {
    param([string] $Name, [string] $Text)

    [System.IO.File]::WriteAllText((Join-Path $script:stateDirectory $Name), $Text, $script:utf8)
}

function Get-StateSnapshot {
    $snapshot = @{}
    foreach($file in @(Get-ChildItem -LiteralPath $script:stateDirectory -File)) {
        $snapshot[$file.Name] = [System.IO.File]::ReadAllBytes($file.FullName)
    }
    $snapshot
}

function Restore-StateSnapshot {
    param([hashtable] $Snapshot)

    foreach($file in @(Get-ChildItem -LiteralPath $script:stateDirectory -File)) {
        Remove-Item -LiteralPath $file.FullName -Force
    }
    foreach($name in $Snapshot.Keys) {
        [System.IO.File]::WriteAllBytes((Join-Path $script:stateDirectory $name), $Snapshot[$name])
    }
}

function Get-CurrentDirectory {
    [System.IO.File]::ReadAllText((Join-Path $script:stateDirectory 'cwd')).Trim()
}

# Reads a file another process may still hold open.
function Read-SharedText {
    param([string] $Path)

    $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
    $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
    try {
        $reader = New-Object System.IO.StreamReader($stream, $script:utf8)
        $reader.ReadToEnd()
    } finally {
        $stream.Dispose()
    }
}

function Get-ProcessNames {
    param([int[]] $Ids)

    $names = foreach($id in $Ids) {
        $process = Get-Process -Id $id -ErrorAction SilentlyContinue
        if($null -ne $process) {
            $process.ProcessName
        }
    }
    , @($names | Sort-Object)
}

# The processes whose environment carries the block's marker: on Linux, from /proc, where a process the block left in
# the background is found also once its parent has ended.
function Get-MarkedProcesses {
    param([string] $Marker)

    $latin1 = [System.Text.Encoding]::GetEncoding(28591)
    $needle = [string][char]0 + $Marker + [char]0
    $found = New-Object System.Collections.Generic.List[object]
    foreach($directory in [System.IO.Directory]::GetDirectories('/proc')) {
        $name = [System.IO.Path]::GetFileName($directory)
        if($name -notmatch '^\d+$' -or [int]$name -eq $PID) {
            continue
        }
        try {
            $environment = $latin1.GetString([System.IO.File]::ReadAllBytes("$directory/environ"))
        } catch {
            continue
        }
        if(-not ([string][char]0 + $environment).Contains($needle)) {
            continue
        }
        $command = '?'
        try {
            $command = [System.IO.File]::ReadAllText("$directory/comm").Trim()
        } catch {
        }
        $found.Add([pscustomobject]@{ Id = [int]$name; Name = $command })
    }
    , $found.ToArray()
}

# Stops every process that carries the block's marker, again until none is left, and returns their names and whether
# none was left within ten seconds.
function Stop-MarkedProcesses {
    param([string] $Marker)

    $stopped = @{}
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    while($true) {
        $marked = Get-MarkedProcesses $Marker
        if($marked.Length -eq 0) {
            return [pscustomobject]@{ Names = @($stopped.Values | Sort-Object); All = $true }
        }
        if([DateTime]::UtcNow -gt $deadline) {
            return [pscustomobject]@{ Names = @($marked | ForEach-Object { $_.Name } | Sort-Object); All = $false }
        }
        foreach($entry in $marked) {
            $stopped[$entry.Id] = $entry.Name
            try {
                [System.Diagnostics.Process]::GetProcessById($entry.Id).Kill()
            } catch {
            }
        }
        Start-Sleep -Milliseconds 50
    }
}

# Runs one attempt of a block in a shell process of its own, then stops every process the block started that still
# runs when the shell has exited or the attempt has run out of time, so no process outlives its block and no process
# holds the block's streams. On Windows the shell runs in a job object of its own (Start-BlockJob) and writes its
# streams to files; elsewhere the walker copies the shell's streams into the files, and every process the block starts
# carries the block's marker in its environment. On a system without /proc, such as macOS, the walker stops the
# shell's process tree at the timeout, and a process the block leaves in the background keeps running.
function Invoke-BlockProcess {
    param($Step, [string] $WrapperPath, [int] $Attempt)

    $stem = Join-Path $script:walkerDirectory ('block-{0:D3}-attempt-{1}' -f $Step.Number, $Attempt)
    $stdoutPath = $stem + '.stdout'
    $stderrPath = $stem + '.stderr'
    $exitPath = Join-Path $script:stateDirectory 'exit'
    if(Test-Path -LiteralPath $exitPath) {
        Remove-Item -LiteralPath $exitPath -Force
    }
    $arguments = @('--noprofile', '--norc', $WrapperPath)
    if($Shell -eq 'pwsh') {
        $arguments = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $WrapperPath)
    }
    $stopped = @()
    $stoppedAll = $true
    $started = [System.Diagnostics.Stopwatch]::StartNew()
    if($script:onWindows) {
        $commandLine = (@(@($script:shellPath) + $arguments | ForEach-Object { ConvertTo-CommandLineArgument $_ }) -join ' ')
        $job = Start-BlockJob $script:shellPath $commandLine $script:workDirectory $script:emptyInputPath $stdoutPath $stderrPath
        try {
            $timedOut = -not (Wait-BlockJob $job ($TimeoutSeconds * 1000))
            $stopped = Get-ProcessNames (Get-BlockJobProcessIds $job)
            $stoppedAll = Stop-BlockJob $job 10000
            $exitCode = Get-BlockJobExitCode $job
        } finally {
            Close-BlockJob $job
        }
    } else {
        $markerValue = [Guid]::NewGuid().ToString('N')
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $script:shellPath
        foreach($argument in $arguments) {
            $startInfo.ArgumentList.Add($argument)
        }
        $startInfo.WorkingDirectory = $script:workDirectory
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardInput = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.Environment[$blockMarkerName] = $markerValue
        $stdoutFile = [System.IO.File]::Create($stdoutPath)
        $stderrFile = [System.IO.File]::Create($stderrPath)
        try {
            $process = [System.Diagnostics.Process]::Start($startInfo)
            $process.StandardInput.Close()
            $copies = [System.Threading.Tasks.Task[]]@($process.StandardOutput.BaseStream.CopyToAsync($stdoutFile), $process.StandardError.BaseStream.CopyToAsync($stderrFile))
            $timedOut = -not $process.WaitForExit($TimeoutSeconds * 1000)
            if(Test-Path -LiteralPath '/proc' -PathType Container) {
                $result = Stop-MarkedProcesses "$blockMarkerName=$markerValue"
                $stopped = $result.Names
                $stoppedAll = $result.All
            } elseif($timedOut) {
                Stop-ProcessTree $process
            }
            $exitCode = -1
            if($process.WaitForExit(10000)) {
                $exitCode = $process.ExitCode
            } else {
                $stoppedAll = $false
                $stopped = @($stopped) + @('the shell')
            }
            # A process the walker could not find still holds the block's streams, and its output is not complete.
            if(-not [System.Threading.Tasks.Task]::WaitAll($copies, 10000)) {
                $stoppedAll = $false
                $stopped = @($stopped) + @('a process without the block''s marker that holds its output')
            }
        } finally {
            $stdoutFile.Dispose()
            $stderrFile.Dispose()
        }
    }
    $started.Stop()
    $failedLine = 0
    if(Test-Path -LiteralPath $exitPath) {
        $exitLines = @(Split-TextLines ([System.IO.File]::ReadAllText($exitPath)))
        if($exitLines.Length -gt 1 -and $exitLines[1] -match '^\d+$') {
            $failedLine = [int]$exitLines[1]
        }
    }
    [pscustomobject]@{
        ExitCode = $exitCode
        TimedOut = $timedOut
        Seconds = $started.Elapsed.TotalSeconds
        Stdout = Read-SharedText $stdoutPath
        Stderr = Read-SharedText $stderrPath
        FailedLine = $failedLine
        Stopped = $stopped
        StoppedAll = $stoppedAll
    }
}

function Write-Stream {
    param([string] $Name, [AllowEmptyString()] [string] $Text)

    $lines = Get-PrintedLines $Text
    if($lines.Length -eq 0) {
        Write-Transcript "  ${Name}: none"
        return
    }
    Write-Transcript "  ${Name}:"
    Write-IndentedLines $lines
}

# Whether a line of a block continues on the next: in bash it ends with an unescaped backslash, a pipe, && or ||, and
# in PowerShell with a backtick or a pipe. A comment never continues.
function Test-ContinuedLine {
    param([string] $Line)

    $text = $Line.TrimEnd()
    if($text.TrimStart().StartsWith('#')) {
        return $false
    }
    if($Shell -eq 'pwsh') {
        return $text.EndsWith('`') -or $text.EndsWith('|')
    }
    $text -match '(?<!\\)(?:\\\\)*\\$' -or $text -match '(?:\||&&)$'
}

# The first line of the command a shell named by one of its lines. bash names a command spread over several lines by
# one of them, often not the first, and the walker names it by the line it starts on.
function Get-CommandStartLine {
    param([string[]] $Lines, [int] $Line)

    $first = $Line
    while($first -gt 1 -and (Test-ContinuedLine $Lines[$first - 2])) {
        $first--
    }
    $first
}

function Invoke-RunStep {
    param($Step)

    $extension = 'sh'
    $template = $bashWrapperTemplate
    $encoding = $script:utf8
    $statePath = ConvertTo-BashPath $script:stateDirectory
    if($Shell -eq 'pwsh') {
        $extension = 'ps1'
        $template = $pwshWrapperTemplate
        $encoding = $script:utf8Bom
        $statePath = $script:stateDirectory
    }
    $blockPath = Join-Path $script:walkerDirectory ('block-{0:D3}.{1}' -f $Step.Number, $extension)
    $wrapperPath = Join-Path $script:walkerDirectory ('block-{0:D3}-wrapper.{1}' -f $Step.Number, $extension)
    [System.IO.File]::WriteAllText($blockPath, (Join-ScriptLines $Step.Text), $encoding)
    $blockReference = $blockPath
    if($Shell -eq 'bash') {
        $blockReference = ConvertTo-BashPath $blockPath
    }
    $wrapper = $template.Replace('@STATE@', (ConvertTo-SingleQuoted $statePath $Shell)).Replace('@BLOCK@', (ConvertTo-SingleQuoted $blockReference $Shell))
    [System.IO.File]::WriteAllText($wrapperPath, $wrapper.Replace("`r`n", "`n"), $encoding)

    Write-Transcript ''
    Write-Transcript ("Block {0}, {1}:{2} ({3})" -f $Step.Number, $script:pageDisplay, $Step.Fence.Line, $Step.Fence.Language)
    Write-IndentedLines $Step.Text

    $retry = $null
    $joined = $Step.Text -join "`n"
    foreach($candidate in $walkProfile.Retries) {
        if($joined.Contains($candidate.Contains)) {
            $retry = $candidate
            break
        }
    }
    $snapshot = Get-StateSnapshot
    $deadline = [DateTime]::UtcNow
    if($null -ne $retry) {
        $deadline = $deadline.AddSeconds($retry.ForSeconds)
    }
    $attempt = 0
    while($true) {
        $attempt++
        $result = Invoke-BlockProcess $Step $wrapperPath $attempt
        $mismatch = -1
        if($result.ExitCode -eq 0 -and -not $result.TimedOut -and $null -ne $Step.Expected) {
            $mismatch = Compare-BlockOutput $Step.ExpectedText $result.Stdout
        }
        $stoppedCount = Format-Count $result.Stopped.Length 'process' 'processes'
        $stoppedNames = $result.Stopped -join ', '
        $passed = $result.ExitCode -eq 0 -and -not $result.TimedOut -and $mismatch -lt 0 -and $result.StoppedAll
        $outcome = [string]::Format($invariant, 'exit {0} after {1:N1} s', $result.ExitCode, $result.Seconds)
        if($result.TimedOut) {
            $outcome = "stopped after $TimeoutSeconds s"
            if($result.Stopped.Length -gt 0) {
                $outcome = "$outcome, with the $stoppedCount it was running: $stoppedNames"
            }
        } else {
            if($mismatch -ge 0) {
                $outcome = $outcome + ', output differs from the page'
            }
            if($result.Stopped.Length -gt 0) {
                $outcome = "$outcome; the walk stopped the $stoppedCount the block left running: $stoppedNames"
            }
        }
        if($passed -or -not $result.StoppedAll -or $null -eq $retry -or [DateTime]::UtcNow.AddSeconds($retry.EverySeconds) -gt $deadline) {
            if($attempt -gt 1) {
                Write-Transcript "  attempt ${attempt}: $outcome"
            } else {
                Write-Transcript "  $outcome"
            }
            break
        }
        Write-Transcript ("  attempt {0}: {1}; the profile runs blocks containing ""{2}"" again every {3} s for up to {4} s" -f $attempt, $outcome, $retry.Contains, $retry.EverySeconds, $retry.ForSeconds)
        Restore-StateSnapshot $snapshot
        Start-Sleep -Seconds $retry.EverySeconds
    }
    Write-Stream 'stdout' $result.Stdout
    Write-Stream 'stderr' $result.Stderr

    if(-not $result.StoppedAll) {
        Add-Problem ("{0}:{1}: the walk could not stop every process the block started: {2}" -f $script:pageDisplay, $Step.Fence.Line, ($result.Stopped -join ', '))
        return $false
    }
    if($result.TimedOut) {
        Add-Problem ("{0}:{1}: the block did not finish within {2} s" -f $script:pageDisplay, $Step.Fence.Line, $TimeoutSeconds)
        return $false
    }
    if($result.ExitCode -ne 0) {
        $line = $Step.Fence.Line
        $where = ''
        if($result.FailedLine -gt 0 -and $result.FailedLine -le $Step.Text.Length) {
            $line = $Step.Fence.ContentLine + (Get-CommandStartLine $Step.Text $result.FailedLine) - 1
            $where = ' at this line'
        }
        Add-Problem ("{0}:{1}: the block exited with {2}{3}" -f $script:pageDisplay, $line, $result.ExitCode, $where)
        return $false
    }
    if($null -eq $Step.Expected) {
        return $true
    }
    $expected = $Step.Expected
    if($mismatch -lt 0) {
        Write-Transcript ("  It prints, {0}:{1}: matches" -f $script:pageDisplay, $expected.ContentLine)
        return $true
    }
    $comparable = Get-ComparableLines $Step.ExpectedText
    if($mismatch -lt $comparable.Length) {
        Add-Problem ("{0}:{1}: the block's output does not match this line of the page" -f $script:pageDisplay, ($expected.ContentLine + $mismatch))
    } else {
        Add-Problem ("{0}:{1}: the block printed more lines than the page shows above this line" -f $script:pageDisplay, $expected.EndLine)
    }
    Write-Transcript '  The page shows:'
    for($index = 0; $index -lt $Step.ExpectedText.Length; $index++) {
        $marker = '   '
        if($index -eq $mismatch) {
            $marker = ' > '
        }
        Write-Transcript ("  {0}{1,4} | {2}" -f $marker, ($expected.ContentLine + $index), (ConvertTo-VisibleLine $Step.ExpectedText[$index]))
    }
    $false
}

function Invoke-FileStep {
    param($Step)

    $current = Get-CurrentDirectory
    $target = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($current, $Step.Fence.Title))
    $directory = [System.IO.Path]::GetDirectoryName($target)
    if(-not (Test-Path -LiteralPath $directory)) {
        $null = New-Item -ItemType Directory -Path $directory -Force
    }
    [System.IO.File]::WriteAllText($target, (Join-ScriptLines $Step.Text), $script:utf8)
    Write-Transcript ''
    $noun = 'lines'
    if($Step.Text.Length -eq 1) {
        $noun = 'line'
    }
    Write-Transcript ("File {0}, {1}:{2}: wrote {3} ({4} {5})" -f $Step.FileNumber, $script:pageDisplay, $Step.Fence.Line, $Step.Fence.Title, $Step.Text.Length, $noun)
    Write-IndentedLines $Step.Text
}

function Invoke-SkipStep {
    param($Step)

    Write-Transcript ''
    if($null -ne $Step.Fence.Title) {
        Write-Transcript ("File {0}:{1}: {2} is shown but not written (no-run)" -f $script:pageDisplay, $Step.Fence.Line, $Step.Fence.Title)
    } else {
        Write-Transcript ("Block {0}, {1}:{2} ({3}): shown but not run (no-run)" -f $Step.Number, $script:pageDisplay, $Step.Fence.Line, $Step.Fence.Language)
    }
    Write-IndentedLines $Step.Fence.Content
    if($null -ne $Step.Expected) {
        Write-Transcript ("  It prints, {0}:{1}: not compared, since the block does not run" -f $script:pageDisplay, $Step.Expected.ContentLine)
    }
}

# ---- Setup: everything that stops the walk before its transcript opens -------------------------------------------

function Format-Count {
    param([int] $Count, [string] $Singular, [string] $Plural)

    if($Count -eq 1) {
        return "1 $Singular"
    }
    "$Count $Plural"
}

function Find-Heading {
    param($Items, [int] $StartIndex, [string] $Name)

    for($index = $StartIndex; $index -lt $Items.Length; $index++) {
        if($Items[$index].Kind -eq 'Heading' -and (Test-HeadingName $Items[$index] $Name)) {
            return $index
        }
    }
    -1
}

try {
    $pagePath = Resolve-FullPath $Page
    if(-not (Test-Path -LiteralPath $pagePath -PathType Leaf)) {
        throw "The page $Page does not exist."
    }
    $profileFullPath = Resolve-FullPath $ProfilePath
    $values = @{}
    foreach($entry in $Set) {
        foreach($pair in $entry.Split(',')) {
            if($pair.Trim().Length -eq 0) {
                continue
            }
            $equals = $pair.IndexOf('=')
            if($equals -lt 1) {
                throw "-Set takes name=value pairs; '$pair' is not one."
            }
            $values[$pair.Substring(0, $equals).Trim()] = $pair.Substring($equals + 1)
        }
    }
    $walkProfile = Read-WalkProfile $profileFullPath $values
    $script:shellPath = Find-ShellExecutable $Shell
    if($script:onWindows) {
        Initialize-Win32
    }
    $script:pageDisplay = Get-DisplayPath $pagePath
    $pageLines = @(Split-TextLines ([System.IO.File]::ReadAllText($pagePath, $script:utf8).TrimStart([char]0xFEFF)))
    $items = Read-PageItems $pageLines $script:pageDisplay

    # The range runs from the heading -From names to the end of the section -To names.
    $startIndex = 0
    $endIndex = $items.Length
    $rangeText = 'the whole page'
    if(-not [string]::IsNullOrEmpty($From)) {
        $startIndex = Find-Heading $items 0 $From
        if($startIndex -lt 0) {
            throw "$($script:pageDisplay): no heading is named '$From'."
        }
        $rangeText = "from '$($items[$startIndex].Text)' ($($script:pageDisplay):$($items[$startIndex].Line))"
    }
    if(-not [string]::IsNullOrEmpty($To)) {
        $toIndex = Find-Heading $items $startIndex $To
        if($toIndex -lt 0) {
            throw "$($script:pageDisplay): no heading at or after the start of the range is named '$To'."
        }
        for($index = $toIndex + 1; $index -lt $items.Length; $index++) {
            if($items[$index].Kind -eq 'Heading' -and $items[$index].Level -le $items[$toIndex].Level) {
                $endIndex = $index
                break
            }
        }
        if([string]::IsNullOrEmpty($From)) {
            $rangeText = 'from the start of the page'
        }
        $rangeText = "$rangeText to the end of '$($items[$toIndex].Text)' ($($script:pageDisplay):$($items[$toIndex].Line))"
    }

    if($Shell -eq 'bash') {
        $version = Invoke-NativeCommand $script:shellPath @('--noprofile', '--norc', '-c', 'echo "$BASH_VERSION"')
        $shellVersion = "GNU bash $($version.Stdout.Trim())"
        $strictMode = 'set -Eeuo pipefail'
    } else {
        $version = Invoke-NativeCommand $script:shellPath @('-NoProfile', '-NonInteractive', '-Command', '$PSVersionTable.PSVersion.ToString()')
        $versionText = $version.Stdout.Trim()
        $shellVersion = "PowerShell $versionText"
        $strictMode = "`$ErrorActionPreference = 'Stop'"
        if([version]($versionText -replace '^(\d+\.\d+).*$', '$1') -ge [version]'7.3') {
            $strictMode = "$strictMode and `$PSNativeCommandUseErrorActionPreference = `$true"
        } else {
            $strictMode = "$strictMode, where a failing native command fails the block when no later native command succeeds"
        }
    }
    if($version.ExitCode -ne 0) {
        throw "$($script:shellPath) does not start: $($version.Stderr.Trim())"
    }
} catch {
    [Console]::Error.WriteLine("Invoke-Walkthrough: $($_.Exception.Message)")
    exit 2
}

# ---- The walk -------------------------------------------------------------------------------------------------------

$stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', $invariant)
$unique = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$walkthroughTemp = Join-Path ([System.IO.Path]::GetTempPath()) 'walkthrough'
if([string]::IsNullOrEmpty($Transcript)) {
    $Transcript = Join-Path $walkthroughTemp ('{0}-{1}-{2}.txt' -f [System.IO.Path]::GetFileNameWithoutExtension($pagePath), $stamp, $unique)
}
$transcriptPath = Resolve-FullPath $Transcript
$transcriptDirectory = [System.IO.Path]::GetDirectoryName($transcriptPath)
if(-not (Test-Path -LiteralPath $transcriptDirectory)) {
    $null = New-Item -ItemType Directory -Path $transcriptDirectory -Force
}
$script:transcriptWriter = New-Object System.IO.StreamWriter($transcriptPath, $false, $script:utf8)
$script:transcriptWriter.AutoFlush = $true

$walkRoot = Join-Path $walkthroughTemp ('{0}-{1}' -f $stamp, $unique)
$script:workDirectory = Join-Path $walkRoot 'work'
$script:walkerDirectory = Join-Path $walkRoot 'walker'
$script:stateDirectory = Join-Path $script:walkerDirectory 'state'
$script:emptyInputPath = Join-Path $script:walkerDirectory 'empty-input'
$null = New-Item -ItemType Directory -Path $script:workDirectory -Force
$null = New-Item -ItemType Directory -Path $script:stateDirectory -Force
[System.IO.File]::WriteAllText($script:emptyInputPath, '', $script:utf8)

$savedEnvironment = @{}
$exitCode = 1
try {
    # The steps: the walked shell's blocks, the titled files and the output the page shows after each block.
    $script:substitutionUse = @()
    foreach($substitution in $walkProfile.Substitutions) {
        $script:substitutionUse += [pscustomobject]@{ Changes = 0; Lines = (New-Object 'System.Collections.Generic.SortedSet[int]') }
    }
    $pageProblems = New-Object System.Collections.Generic.List[string]
    $walked = $languagesOfShell[$Shell]
    $alternatives = $languagesOfShell[$otherShell[$Shell]]
    $steps = New-Object System.Collections.Generic.List[object]
    $blockNumber = 0
    $fileNumber = 0
    # The shell blocks right before an "It prints:": one block, or a block and its twin in the other shell right
    # after it, which show one step twice. The output belongs to the group's block of the walked shell, and a group
    # without one shows an output this walk does not compare.
    $group = $null
    $prints = $null
    for($index = $startIndex; $index -lt $endIndex; $index++) {
        $item = $items[$index]
        if($item.Kind -eq 'Heading') {
            $group = $null
            $prints = $null
            continue
        }
        if($item.Kind -eq 'Paragraph') {
            $prints = $null
            if($item.Text -match '(?i)\bit prints:$') {
                $prints = $item
            } else {
                $group = $null
            }
            continue
        }
        if($null -ne $prints) {
            $paragraph = $prints
            $prints = $null
            if($null -ne $group) {
                if($item.Language -ne 'text') {
                    $pageProblems.Add(("{0}:{1}: 'It prints:' is followed by a {2} block, where a text block shows the output" -f $script:pageDisplay, $paragraph.Line, $item.Language))
                } elseif($null -ne $group.Walked) {
                    $group.Walked.Expected = $item
                    if($group.Walked.Kind -eq 'Run') {
                        $group.Walked.ExpectedText = Invoke-ProfileSubstitutions $item.Content $item.ContentLine
                    }
                }
                $group = $null
            }
            continue
        }
        if($null -ne $item.Title) {
            $kind = 'File'
            if($item.NoRun) {
                $kind = 'Skip'
            }
            $fileNumber++
            $steps.Add([pscustomobject]@{ Kind = $kind; Number = 0; FileNumber = $fileNumber; Fence = $item; Text = $null; Expected = $null; ExpectedText = $null })
            $group = $null
            continue
        }
        $family = $null
        if($walked -contains $item.Language) {
            $family = $Shell
        } elseif($alternatives -contains $item.Language) {
            $family = $otherShell[$Shell]
        }
        if($null -eq $family) {
            $group = $null
            continue
        }
        if($null -eq $group -or $group.Size -ne 1 -or $group.Family -eq $family) {
            $group = [pscustomobject]@{ Family = $family; Size = 0; Walked = $null }
        }
        $group.Size = $group.Size + 1
        if($family -eq $Shell) {
            $blockNumber++
            $kind = 'Run'
            if($item.NoRun) {
                $kind = 'Skip'
            }
            $step = [pscustomobject]@{ Kind = $kind; Number = $blockNumber; FileNumber = 0; Fence = $item; Text = $null; Expected = $null; ExpectedText = $null }
            $steps.Add($step)
            $group.Walked = $step
        }
    }

    # Every block and file is substituted and checked before the first one runs.
    foreach($step in $steps) {
        if($step.Kind -eq 'Skip') {
            continue
        }
        $step.Text = Invoke-ProfileSubstitutions $step.Fence.Content $step.Fence.ContentLine
        # Each line a refusal matches is named once for it, in the order of the page's lines.
        $joined = $step.Text -join "`n"
        $refused = New-Object 'System.Collections.Generic.SortedDictionary[int,System.Collections.Generic.List[string]]'
        foreach($refusal in $walkProfile.Refusals) {
            foreach($match in $refusal.Regex.Matches($joined)) {
                $line = $step.Fence.ContentLine + $joined.Substring(0, $match.Index).Split([char]"`n").Length - 1
                if(-not $refused.ContainsKey($line)) {
                    $refused[$line] = New-Object System.Collections.Generic.List[string]
                }
                if(-not $refused[$line].Contains($refusal.Reason)) {
                    $refused[$line].Add($refusal.Reason)
                }
            }
        }
        foreach($line in $refused.Keys) {
            foreach($reason in $refused[$line]) {
                $pageProblems.Add(("{0}:{1}: the profile refuses this line, which {2}" -f $script:pageDisplay, $line, $reason))
            }
        }
        if($step.Kind -eq 'File') {
            $title = $step.Fence.Title
            if([System.IO.Path]::IsPathRooted($title) -or ($title.Replace('\', '/').Split('/') -contains '..')) {
                $pageProblems.Add(("{0}:{1}: the title {2} must name a file inside the walk's folder: a relative path without '..'" -f $script:pageDisplay, $step.Fence.Line, $title))
            }
        }
    }
    if(@($steps | Where-Object { $_.Kind -eq 'Run' }).Length -eq 0) {
        $pageProblems.Add(("{0}: the walked range holds no {1} block to run ({2})" -f $script:pageDisplay, $Shell, ($walked -join ', ')))
    }

    # The header: what is walked, and every way the walk departs from the page.
    Write-Transcript "Walkthrough of $($script:pageDisplay)"
    Write-Transcript "Profile: $(Get-DisplayPath $profileFullPath): $($walkProfile.Description)"
    if($walkProfile.Parameters.Length -gt 0) {
        Write-Transcript ('Profile values: ' + (($walkProfile.Parameters | ForEach-Object { "$_=$($values[$_])" }) -join ', '))
    }
    Write-Transcript "Shell: $Shell, $($script:shellPath) ($shellVersion), each block in a new process under $strictMode"
    Write-Transcript "Range: $rangeText"
    Write-Transcript "Folder: $($script:workDirectory), empty when the walk starts"
    Write-Transcript "Transcript: $transcriptPath"
    Write-Transcript ('Started: ' + [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', $invariant))
    Write-Transcript ''
    Write-Transcript 'As written, except:'
    if($walkProfile.Substitutions.Length -eq 0) {
        Write-Transcript '  Substitutions: none'
    } else {
        Write-Transcript '  Substitutions, each listed once with the page lines it changed:'
        for($index = 0; $index -lt $walkProfile.Substitutions.Length; $index++) {
            $substitution = $walkProfile.Substitutions[$index]
            $use = $script:substitutionUse[$index]
            $detail = 'not used on this page'
            if($use.Changes -gt 0) {
                $lineNoun = 'lines'
                if($use.Lines.Count -eq 1) {
                    $lineNoun = 'line'
                }
                $detail = "$(Format-Count $use.Changes 'change' 'changes'), $lineNoun $(@($use.Lines) -join ', ')"
            }
            Write-Transcript ('    {0}. "{1}" becomes "{2}": {3}' -f ($index + 1), $substitution.Find, $substitution.Replace, $detail)
        }
    }
    if($walkProfile.Environment.Count -eq 0) {
        Write-Transcript '  Environment the profile sets: none'
    } else {
        Write-Transcript ('  Environment the profile sets: ' + (@($walkProfile.Environment.Keys | ForEach-Object { "$_=$($walkProfile.Environment[$_])" }) -join ', '))
    }
    if($Shell -eq 'bash' -and $script:onWindows) {
        Write-Transcript '  Git Bash passes arguments to programs unconverted (MSYS_NO_PATHCONV=1, MSYS2_ARG_CONV_EXCL=*), as bash on Linux does'
    }
    foreach($retry in $walkProfile.Retries) {
        Write-Transcript ('  Retries: a block containing "{0}" that fails runs again every {1} s, for up to {2} s' -f $retry.Contains, $retry.EverySeconds, $retry.ForSeconds)
    }
    foreach($refusal in $walkProfile.Refusals) {
        Write-Transcript ('  Refused: a line matching {0}, which {1}' -f $refusal.Pattern, $refusal.Reason)
    }
    if(@(Get-CleanupNames).Length -gt 0) {
        $listed = @()
        foreach($kind in $cleanupKinds) {
            if($walkProfile.Cleanup.$kind.Length -gt 0) {
                $listed += ('{0} {1}' -f $kind.ToLowerInvariant(), ($walkProfile.Cleanup.$kind -join ', '))
            }
        }
        foreach($label in $walkProfile.Cleanup.Labels) {
            $listed += "every container, volume and network labelled $label"
        }
        Write-Transcript ('  Removed when the walk ends, whether it passes or fails: ' + ($listed -join '; '))
    }

    if($pageProblems.Count -gt 0) {
        Write-Transcript ''
    }
    foreach($problem in $pageProblems) {
        Add-Problem $problem
    }
    if($script:problems.Count -gt 0) {
        throw 'The page or the profile stops the walk before its first block.'
    }

    # An object the cleanup owns that exists already belongs to another walk, running or stopped before its cleanup,
    # and is left alone.
    if(@(Get-CleanupNames).Length -gt 0) {
        $present = Get-OwnedDockerObjects
        $removal = @{ Containers = 'docker rm --force --volumes'; Volumes = 'docker volume rm'; Networks = 'docker network rm' }
        foreach($kind in $cleanupKinds) {
            foreach($name in $present[$kind]) {
                $noun = $kind.ToLowerInvariant().TrimEnd('s')
                Add-Problem ("The $noun $name exists already: another walk with this profile is running, or one stopped before its cleanup. Remove it ($($removal[$kind]) $name) and walk again.")
            }
        }
        if($script:problems.Count -gt 0) {
            throw 'An object the cleanup owns exists already.'
        }
        Write-Transcript '  Nothing the cleanup removes exists before the walk.'
    }

    if($Shell -eq 'bash') {
        $baseline = Invoke-NativeCommand $script:shellPath @('--noprofile', '--norc', '-c', 'compgen -v')
        Write-StateFile 'baseline' $baseline.Stdout.Replace("`r", '')
        Write-StateFile 'cwd' ((ConvertTo-BashPath $script:workDirectory) + "`n")
    } else {
        Write-StateFile 'cwd' ($script:workDirectory + "`n")
    }
    $environment = [ordered]@{}
    foreach($name in $walkProfile.Environment.Keys) {
        $environment[$name] = $walkProfile.Environment[$name]
    }
    if($Shell -eq 'bash' -and $script:onWindows) {
        $environment['MSYS_NO_PATHCONV'] = '1'
        $environment['MSYS2_ARG_CONV_EXCL'] = '*'
    }
    foreach($name in $environment.Keys) {
        $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $environment[$name])
    }

    $ran = 0
    $written = 0
    $skipped = 0
    $compared = 0
    try {
        for($index = 0; $index -lt $steps.Count; $index++) {
            $step = $steps[$index]
            if($step.Kind -eq 'Skip') {
                Invoke-SkipStep $step
                $skipped++
                continue
            }
            if($step.Kind -eq 'File') {
                Invoke-FileStep $step
                $written++
                continue
            }
            $ran++
            if(-not (Invoke-RunStep $step)) {
                $rest = @()
                for($later = $index + 1; $later -lt $steps.Count; $later++) {
                    $rest += ('{0}:{1}' -f $script:pageDisplay, $steps[$later].Fence.Line)
                }
                if($rest.Length -gt 0) {
                    Write-Transcript ''
                    Write-Transcript ('Not reached: ' + ($rest -join ', '))
                }
                break
            }
            if($null -ne $step.Expected) {
                $compared++
            }
        }
    } finally {
        Invoke-Cleanup
    }

    $summary = '{0} run, {1} written, {2} shown but not run (no-run), {3} matched' -f (Format-Count $ran 'block' 'blocks'), (Format-Count $written 'file' 'files'), (Format-Count $skipped 'block' 'blocks'), (Format-Count $compared 'output' 'outputs')
    Write-Transcript ''
    if($script:problems.Count -gt 0) {
        Write-Transcript "Result: failed, at the problem named above ($summary)"
        $exitCode = 1
    } else {
        Write-Transcript "Result: passed ($summary)"
        $exitCode = 0
    }
} catch {
    if($script:problems.Count -eq 0) {
        Add-Problem $_.Exception.Message
    }
    Write-Transcript ''
    Write-Transcript 'Result: failed, at the problem named above'
    $exitCode = 1
} finally {
    foreach($name in $savedEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name])
    }
    if($KeepWorkDirectory) {
        Write-Transcript "Kept: $walkRoot"
    } else {
        try {
            Remove-Item -LiteralPath $walkRoot -Recurse -Force
        } catch {
            Write-Transcript "The walk's folder $walkRoot could not be removed: $($_.Exception.Message)"
        }
    }
    $script:transcriptWriter.Dispose()
    $script:transcriptWriter = $null
    Write-Host "Transcript: $transcriptPath"
}
exit $exitCode
