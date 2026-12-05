# The one quoting of a command-line argument that the walker and its fixture test share. A Windows program, docker.exe
# and .NET on every platform split ProcessStartInfo.Arguments as CommandLineToArgvW and the C runtime do, so each
# argument is quoted to read back unchanged. The fixture test holds it to the quoting cases of the mnemic repository's
# Scripts/Release/Tests/ReleaseScripts.Cases.ps1, whose ConvertTo-WindowsArgument quotes the same way.

Set-StrictMode -Version Latest

# Quotes one argument so that CommandLineToArgvW and the C runtime read it back unchanged.
function ConvertTo-CommandLineArgument {
    param([AllowEmptyString()] [string] $Value)

    if($Value.Length -gt 0 -and $Value -notmatch '[\s"]') {
        return $Value
    }
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $backslashes = 0
    foreach($character in $Value.ToCharArray()) {
        if($character -eq [char]'\') {
            $backslashes++
            continue
        }
        if($character -eq [char]'"') {
            [void]$builder.Append([char]'\', 2 * $backslashes + 1)
        } else {
            [void]$builder.Append([char]'\', $backslashes)
        }
        [void]$builder.Append($character)
        $backslashes = 0
    }
    [void]$builder.Append([char]'\', 2 * $backslashes)
    [void]$builder.Append('"')
    $builder.ToString()
}

Export-ModuleMember -Function ConvertTo-CommandLineArgument
