# Offline regression test for Windows PowerShell 5.1 and PowerShell 7.
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot '..\matugen\leopard-colours.ps1'
$dir = Join-Path ([IO.Path]::GetTempPath()) ('glazelia colours ' + [guid]::NewGuid().ToString('N'))
$config = Join-Path $dir 'config.toml'
$cli = Join-Path $dir 'stub.cmd'
$calls = Join-Path $dir 'calls.txt'
$fail = Join-Path $dir 'fail'
$bom = [Text.UTF8Encoding]::new($true)
$crlf = [Environment]::NewLine
$fixture = @(
    '[other]'
    'active_border_color = "CBA6F7"'
    ''
    '[appearance]'
    'active_border = true'
    '# active_border_color = "CBA6F7"'
    'active_border_color = "TARGET"  # keep CBA6F7 here'
    'inactive_border_color = "CBA6F7"'
    '[another]'
    'active_border_color = "CBA6F7"'
    ''
) -join $crlf

function Assert-Reloads([int]$Count) {
    $actual = [IO.File]::ReadAllLines($calls) -join ','
    if ($actual -cne (@('reload') * $Count -join ',')) {
        throw "Expected $Count reload calls, got '$actual'"
    }
}

function Assert-Config([string]$Colour) {
    # Decode raw bytes so the BOM stays visible. Only the target hex digits may vary in case.
    $actual = $bom.GetString([IO.File]::ReadAllBytes($config))
    $expected = [regex]::Escape([char]0xfeff + $fixture).Replace('TARGET', "(?i:$Colour)")
    if ($actual -cnotmatch "\A$expected\z") { throw "Wrong colour or altered TOML for $Colour" }
}

function Assert-Unchanged([string]$Colour, [switch]$ExpectError) {
    # Use a known old timestamp so even a fast, byte-identical rewrite is detected.
    [IO.File]::SetLastWriteTimeUtc($config, [datetime]'2001-01-01')
    $modified = [IO.File]::GetLastWriteTimeUtc($config)
    $before = [IO.File]::ReadAllBytes($config)
    try { & $scriptPath -ConfigPath $config -Cli $cli -Colour $Colour }
    catch {
        if (!$ExpectError) { throw }
        $ExpectError = $false
    }
    if ($ExpectError) { throw "Accepted invalid colour $Colour" }
    if ([IO.File]::GetLastWriteTimeUtc($config) -ne $modified -or
        ![Linq.Enumerable]::SequenceEqual($before, [IO.File]::ReadAllBytes($config))) {
        throw "Unexpected write for $Colour"
    }
    Assert-Reloads 2
}

[void][IO.Directory]::CreateDirectory($dir)
try {
    [IO.File]::WriteAllLines($cli, [string[]]@(
        '@echo off'
        '>>"%~dp0calls.txt" echo %*'
        'if exist "%~dp0fail" exit /b 17'
        'exit /b 0'
    ), [Text.Encoding]::ASCII)
    $initial = $fixture.Replace('TARGET', 'CBA6F7')
    [IO.File]::WriteAllText($config, $initial, $bom)
    $count = 0
    foreach ($colour in '12abcd', 'ef3456') {
        & $scriptPath -ConfigPath $config -Cli $cli -Colour "#$colour"
        Assert-Config $colour
        Assert-Reloads (++$count)
    }
    Assert-Unchanged '#eF3456'
    Assert-Unchanged '#gg1122' -ExpectError
    [IO.File]::WriteAllText($config, $initial.Replace('active_border = true', 'active_border = false'), $bom)
    Assert-Unchanged '#112233'

    [IO.File]::WriteAllText($config, $initial, $bom)
    $original = [IO.File]::ReadAllBytes($config)
    [IO.File]::WriteAllText($fail, '')
    $failed = $false
    try { & $scriptPath -ConfigPath $config -Cli $cli -Colour '#abcdef' }
    catch { $failed = $true }
    Assert-Reloads 3
    if (!$failed) { throw 'A failed reload must raise an error' }
    if (![Linq.Enumerable]::SequenceEqual($original, [IO.File]::ReadAllBytes($config))) {
        throw 'A failed reload did not restore the original configuration'
    }
    [IO.File]::Delete($fail)
    & $scriptPath -ConfigPath $config -Cli $cli -Colour '#abcdef'
    Assert-Reloads 4
    Assert-Config 'abcdef'
    'Leopard border colour regression tests passed.'
} finally {
    foreach ($path in $config, $cli, $calls, $fail) { [IO.File]::Delete($path) }
    [IO.Directory]::Delete($dir)
}
