# Colours YASB (and tacky-borders) from the current Windows wallpaper with matugen.
# FrameWallpaperSync runs it when the wallpaper changes, and the guide's settings when a new Material You
# scheme or mode is picked; each passes -Scheme and -Mode, which the theme's settings keep.
# -Image is an explicit preview from the picker or Wallpaper Engine. -PrimaryWallpaper is the watcher's
# per-monitor Windows path, which can differ from the combined wallpaper in the registry.
param([string]$Scheme = 'scheme-smart', [string]$Mode = 'dark', [string]$Image,
    [ValidateSet("on","off")][string]$WiriMode = "off", [string]$WiriConfig, [string]$LeopardCli,
    [string]$PrimaryWallpaper)

$wiriScript = Join-Path $PSScriptRoot "wiri-colours.ps1"
if ($WiriConfig -and $WiriMode -eq "off") { & $wiriScript -ConfigPath $WiriConfig }

$s = $Scheme
$m = $Mode

$wallpaper = if ($Image) { $Image }
    elseif ($PrimaryWallpaper -and [IO.File]::Exists($PrimaryWallpaper)) { $PrimaryWallpaper }
    else { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper }
if (-not $wallpaper) { Write-Error 'No wallpaper set'; exit 1 }

# matugen from the PATH, or where `cargo install matugen` puts it
$matugen = (Get-Command matugen -ErrorAction SilentlyContinue).Source
if (-not $matugen) { $matugen = Join-Path $env:USERPROFILE '.cargo\bin\matugen.exe' }
if (-not [IO.File]::Exists($matugen)) { Write-Error 'matugen executable not found'; exit 1 }
# config.toml names YASB's config folder {yasb}; matugen gets a copy with the real folder
$yasb = if ($env:YASB_CONFIG_HOME) { $env:YASB_CONFIG_HOME } else { Join-Path $env:USERPROFILE '.config\yasb' }
$config = Join-Path $env:TEMP 'yasbelestia-matugen.toml'
[IO.File]::WriteAllText($config, [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'config.toml')).Replace('{yasb}', $yasb.Replace('\', '/')))
& $matugen image $wallpaper -c $config -m $m -t $s --source-color-index 0
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# tacky-borders: only its colour lines are rewritten, and it reloads the file by itself (watch_config_changes)
$tackyConfig = Join-Path $env:USERPROFILE '.config\tacky-borders\config.yaml'
$tackyColors = Join-Path $PSScriptRoot 'tacky-colors.txt'
if (Test-Path -LiteralPath $tackyColors) {
    $c = @{}
    Get-Content -LiteralPath $tackyColors | ForEach-Object { $k, $v = $_ -split '=', 2; if ($v) { $c[$k.Trim()] = $v.Trim() } }
    if ($WiriConfig -and $WiriMode -eq "on") { & $wiriScript -ConfigPath $WiriConfig -Colours $c -Enabled }
    if ($LeopardCli) {
        try { & (Join-Path $PSScriptRoot "leopard-colours.ps1") -Cli $LeopardCli -Colour $c.active }
        catch { Write-Error "Could not sync LeopardWM's border: $_" }
    }
    if (!(Test-Path -LiteralPath $tackyConfig)) { $c = $null }
}
if ($c -and (Test-Path -LiteralPath $tackyConfig)) {
    $old = [IO.File]::ReadAllText($tackyConfig)
    $new = $old -replace '(?m)(^  active_color:\s*\r?\n\s*colors: )\[[^\]]*\]', "`${1}[`"$($c.active)`", `"$($c.active)`"]"
    $new = $new -replace '(?m)(^  inactive_color:\s*\r?\n\s*colors: )\[[^\]]*\]', "`${1}[`"$($c.inactive)`", `"$($c.inactive)`"]"
    $new = $new -replace '(stack_color: )"[^"]*"', "`${1}`"$($c.stack)`""
    $new = $new -replace '(monocle_color: )"[^"]*"', "`${1}`"$($c.monocle)`""
    $new = $new -replace '(floating_color: )"[^"]*"', "`${1}`"$($c.floating)`""
    if ($new -ne $old) { [IO.File]::WriteAllText($tackyConfig, $new) }
}

# Your own extra targets, if any: local.ps1 next to this script gets matugen, the picture and the scheme
$local = Join-Path $PSScriptRoot 'local.ps1'
if (Test-Path -LiteralPath $local) {
    & $local -Matugen $matugen -Wallpaper $wallpaper -Mode $m -Scheme $s -Preview:([bool]$Image)
}
"$s $m"
