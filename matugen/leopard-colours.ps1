# Mirror the wallpaper accent only in the enabled native border. Leave tab colours
# and the static chezmoi defaults alone. A late connection reuses the last palette.
param(
    [Parameter(Mandatory)][string]$Cli,
    [string]$ConfigPath = (Join-Path $env:APPDATA 'leopardwm\config\config.toml'),
    [string]$Colour
)
$ErrorActionPreference = 'Stop'
if (!(Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return }
if (!$PSBoundParameters.ContainsKey('Colour')) {
    $palette = Join-Path $PSScriptRoot 'tacky-colors.txt'
    if (!(Test-Path -LiteralPath $palette -PathType Leaf)) { return }
    $Colour = (ConvertFrom-StringData ([IO.File]::ReadAllText($palette))).active
}
if ($Colour -notmatch '\A#[0-9a-fA-F]{6}\z') { throw 'Invalid LeopardWM border colour' }

$original = [IO.File]::ReadAllBytes($ConfigPath)
$utf8 = [Text.UTF8Encoding]::new($false, $true)
# Decode the BOM as a character to preserve it when writing the file back.
$text = $utf8.GetString($original)
$section = [regex]::Match($text, '(?ms)^\uFEFF?[ \t]*\[appearance\][ \t]*(?:#[^\n]*)?\r?\n.*?(?=^[ \t]*\[|\z)')
if (!$section.Success -or $section.Value -cnotmatch '(?m)^[ \t]*active_border[ \t]*=[ \t]*true[ \t]*(?:#[^\n]*)?\r?$') { return }
$line = [regex]::Match($section.Value, '(?m)^[ \t]*active_border_color[ \t]*=[ \t]*(["''])(?<rgb>[a-fA-F0-9]{6})\1[ \t]*(?:#[^\n]*)?\r?$')
if (!$line.Success) { throw 'Expected an RGB active_border_color in [appearance]' }
$old = $line.Groups['rgb']
$rgb = $Colour.Substring(1).ToUpperInvariant()
if ($old.Value -eq $rgb) { return }
$offset = $section.Index + $old.Index
$updated = $text.Remove($offset, 6).Insert($offset, $rgb)
$temp = "$ConfigPath.$([guid]::NewGuid()).tmp"
try {
    [IO.File]::WriteAllText($temp, $updated, $utf8)
    if ($utf8.GetString([IO.File]::ReadAllBytes($ConfigPath)) -cne $text) {
        throw 'LeopardWM configuration changed while syncing the border'
    }
    [IO.File]::Replace($temp, $ConfigPath, [NullString]::Value)
    try {
        & $Cli reload | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "lwm reload failed ($LASTEXITCODE)" }
    } catch {
        # Leave a failed change retryable without losing edits made during reload.
        if ($utf8.GetString([IO.File]::ReadAllBytes($ConfigPath)) -ceq $updated) {
            [IO.File]::WriteAllBytes($temp, $original)
            [IO.File]::Replace($temp, $ConfigPath, [NullString]::Value)
        }
        throw
    }
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
}
