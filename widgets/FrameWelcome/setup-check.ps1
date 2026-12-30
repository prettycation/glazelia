# What the theme uses, for the welcome guide, as JSON: whether each program is installed. The fonts are checked in QML.
param([string]$Engine = $env:WALLPAPER_ENGINE_HOME, [switch]$RunningManagers)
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

function Found($name) { [bool](Get-Command $name -CommandType Application -ErrorAction SilentlyContinue) }

function Find-LeopardCli {
    # Start the event stream directly so stopping it also stops the CLI behind a Scoop shim.
    $cli = Get-Command 'lwm.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cli) {
        $shim = [IO.Path]::ChangeExtension($cli.Path, '.shim')
        foreach ($line in (Get-Content -LiteralPath $shim -Encoding UTF8 -ErrorAction SilentlyContinue)) {
            if ($line -match '^\s*path\s*=\s*"([^"]+)"\s*$' -and (Test-Path -LiteralPath $Matches[1] -PathType Leaf)) {
                return $Matches[1]
            }
        }
        return $cli.Path
    }
    return ''
}

# Workspace discovery must work even if the full setup check times out.
$leopardCli = Find-LeopardCli
$tools = [ordered]@{
    glazewm = (Test-Path (Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\glazewm.exe')) -or (Found 'glazewm.exe')
    wiri = (Found "wiri.exe") -and (Found "wiri-ctl.exe")
    leopardwm = [bool]$leopardCli -and (Found 'leopardwm.exe')
    leopardCli = $leopardCli
}
if ($RunningManagers) {
    # A different user's daemon cannot serve this desktop's IPC stream.
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $running = @{ wiri = $false; leopardwm = $false; installed = $tools }
    foreach ($process in [Diagnostics.Process]::GetProcesses()) {
        if ($process.ProcessName -in 'wiri', 'leopardwm' -and $process.SessionId -eq $session) {
            $running[$process.ProcessName] = $true
        }
    }
    $running | ConvertTo-Json -Compress
    return
}

Add-Type -AssemblyName System.Drawing
$fonts = (New-Object System.Drawing.Text.InstalledFontCollection).Families.Name
($tools + [ordered]@{
    matugen = (Found 'matugen') -or (Test-Path (Join-Path $env:USERPROFILE '.cargo\bin\matugen.exe'))
    wallpaperEngine = Find-WallpaperEngine
    pawnio = Test-Path (Join-Path $env:ProgramFiles 'PawnIO\PawnIOLib.dll')
    sensors = Test-Path (Join-Path $env:ProgramFiles 'yasbelestia\sensors.ps1')
    # Earlier versions' task, which only read Ryzen's temperature; installing the sensors replaces it
    cpuTemp = Test-Path (Join-Path $env:ProgramFiles 'yasbelestia\cpu-temp.ps1')
    # Downloaded and installed by the guide (install-fonts.ps1)
    fonts = ($fonts -contains 'Rubik') -and ($fonts -contains 'Material Symbols Rounded')
}) | ConvertTo-Json -Compress
