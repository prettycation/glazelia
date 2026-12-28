# What the theme uses, for the welcome guide, as JSON: whether each program is installed. The fonts are checked in QML.
param([string]$Engine = $env:WALLPAPER_ENGINE_HOME)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'SilentlyContinue'

function Find-WallpaperEngine {
    $running = Get-Process wallpaper64, wallpaper32 -ErrorAction SilentlyContinue |
        Where-Object Path | Select-Object -First 1
    $folders = @($Engine)
    if ($running) { $folders += Split-Path -LiteralPath $running.Path }
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam').SteamPath
    if (!$steam) { $steam = Join-Path ${env:ProgramFiles(x86)} 'Steam' }
    $libraries = @($steam)
    foreach ($line in (Get-Content -LiteralPath (Join-Path $steam 'steamapps\libraryfolders.vdf') -Encoding UTF8)) {
        if ($line -match '^\s*"path"\s+"([^"]+)"') { $libraries += $Matches[1].Replace('\\', '\') }
    }
    foreach ($library in $libraries) { $folders += Join-Path $library 'steamapps\common\wallpaper_engine' }
    foreach ($folder in $folders) {
        if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'wallpaper64.exe') -PathType Leaf)) {
            return (Get-Item -LiteralPath $folder).FullName.Replace('\', '/')
        }
    }
    return ''
}

function Found($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

Add-Type -AssemblyName System.Drawing
$fonts = (New-Object System.Drawing.Text.InstalledFontCollection).Families.Name
[ordered]@{
    glazewm = (Found 'glazewm') -or (Test-Path (Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\glazewm.exe'))
    wiri = (Found "wiri.exe") -and (Found "wiri-ctl.exe")
    matugen = (Found 'matugen') -or (Test-Path (Join-Path $env:USERPROFILE '.cargo\bin\matugen.exe'))
    wallpaperEngine = Find-WallpaperEngine
    pawnio = Test-Path (Join-Path $env:ProgramFiles 'PawnIO\PawnIOLib.dll')
    sensors = Test-Path (Join-Path $env:ProgramFiles 'yasbelestia\sensors.ps1')
    # Earlier versions' task, which only read Ryzen's temperature; installing the sensors replaces it
    cpuTemp = Test-Path (Join-Path $env:ProgramFiles 'yasbelestia\cpu-temp.ps1')
    # Downloaded and installed by the guide (install-fonts.ps1)
    fonts = ($fonts -contains 'Rubik') -and ($fonts -contains 'Material Symbols Rounded')
} | ConvertTo-Json -Compress
