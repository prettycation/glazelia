$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$evidence = Join-Path $env:RUNNER_TEMP 'wiri-evidence'
$env:YASB_CONFIG_HOME = Join-Path $env:RUNNER_TEMP 'wiri-config'
New-Item -ItemType Directory -Force $evidence, $env:YASB_CONFIG_HOME | Out-Null
function Install-ReleaseMsi($repo, $tag, $asset) {
    $release = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/tags/$tag" -Headers @{ Authorization = "Bearer $env:GH_TOKEN"; 'User-Agent' = 'yasbelestia-ci' }
    $file = $release.assets | Where-Object name -eq $asset | Select-Object -First 1
    if (!$file) { throw "Missing $asset in $repo / $tag" }
    Write-Host "Installing $($release.name) [$($release.target_commitish)]"
    $msi = Join-Path $env:RUNNER_TEMP $asset
    Invoke-WebRequest $file.browser_download_url -OutFile $msi
    $hash = (Get-FileHash $msi -Algorithm SHA256).Hash.ToLowerInvariant()
    if (!$file.digest -or $file.digest -ne "sha256:$hash") { throw "SHA256 mismatch for $asset" }
    $log = Join-Path $evidence "$asset.log"
    $p = Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart /l*v `"$log`"" -Wait -PassThru
    if ($p.ExitCode -notin 0,3010) { throw "$asset installation failed ($($p.ExitCode))" }
}
function Wait-For($description, [scriptblock]$condition, [int]$seconds = 60) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        try { if (& $condition) { Write-Host "PASS: $description"; return } }
        catch { Write-Verbose "$_" }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "Timed out: $description. Last workspace state: $(Get-Content (Join-Path $env:YASB_CONFIG_HOME 'wiri-smoke.json') -Raw -ErrorAction SilentlyContinue)"
}
function Read-Probe {
    Get-Content (Join-Path $env:YASB_CONFIG_HOME 'wiri-smoke.json') -Raw | ConvertFrom-Json
}
function Get-BarCount {
    [BarCheck]::Count()
}
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class BarCheck {
    private delegate bool EnumProc(IntPtr hwnd, IntPtr arg);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc proc, IntPtr arg);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
    public static bool Above(string panel, string fixture) {
        int index = 0, panelIndex = -1, fixtureIndex = -1;
        EnumWindows((hwnd, arg) => {
            var title = new StringBuilder(256);
            GetWindowText(hwnd, title, title.Capacity);
            if (IsWindowVisible(hwnd)) {
                if (title.ToString() == panel) panelIndex = index;
                if (title.ToString() == fixture) fixtureIndex = index;
                index++;
            }
            return true;
        }, IntPtr.Zero);
        return panelIndex >= 0 && fixtureIndex >= 0 && panelIndex < fixtureIndex;
    }
    public static int Count() {
        int count = 0;
        EnumWindows((hwnd, arg) => {
            var title = new StringBuilder(256);
            GetWindowText(hwnd, title, title.Capacity);
            if (IsWindowVisible(hwnd) && title.ToString() == "YasbBar") count++;
            return true;
        }, IntPtr.Zero);
        return count;
    }
}
'@
$ctl = $null
$yasbc = $null
$fixture = $null
$fixture2 = $null
function Save-Probe($name) {
    Read-Probe | ConvertTo-Json -Depth 12 | Set-Content (Join-Path $evidence "$name.json")
}
function Send-Control($action) {
    Set-Content (Join-Path $env:YASB_CONFIG_HOME 'wiri-control-command.txt') $action
}
try {
    node --test "$PSScriptRoot/test-wiri-state.cjs"
    if ($LASTEXITCODE) { throw 'Wiri state tests failed' }
    Install-ReleaseMsi 'amnweb/yasb' 'dev' 'yasb-dev-x64.msi'
    $yasb = Join-Path $env:ProgramFiles 'YASB\yasb.exe'
    $yasbc = Join-Path $env:ProgramFiles 'YASB\yasbc.exe'
    if ((& $yasbc --version | Out-String) -notmatch 'v3\.0\.\d+') { throw 'Expected YASB 3.0' }
    $release = Invoke-RestMethod 'https://api.github.com/repos/jolionlands/wiri/releases/tags/v0.3.1' -Headers @{ Authorization = "Bearer $env:GH_TOKEN"; 'User-Agent' = 'glazelia-ci' }
    $asset = @($release.assets | Where-Object name -Match '(?i)x86_64.*\.zip$')
    if ($asset.Count -ne 1) { throw 'Wiri x64 release asset not found' }
    $zip = Join-Path $env:RUNNER_TEMP 'wiri.zip'
    & curl.exe -fsSL --retry 3 $asset[0].browser_download_url -o $zip
    if ($LASTEXITCODE) { throw 'Wiri download failed' }
    if ($asset[0].digest -and $asset[0].digest -ne "sha256:$((Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant())") { throw 'Wiri release SHA256 mismatch' }
    $folder = Join-Path $env:RUNNER_TEMP 'wiri'
    Expand-Archive $zip $folder -Force
    $ctl = (Get-ChildItem $folder -Recurse -Filter wiri-ctl.exe | Select-Object -First 1).FullName
    $wm = (Get-ChildItem $folder -Recurse -Filter wiri.exe | Select-Object -First 1).FullName
    $env:PATH = "$(Split-Path $ctl);$env:PATH"
    & $ctl --version
    Copy-Item config.yaml, manifest.json, changelog.json, layouts, matugen, themes, widgets -Destination $env:YASB_CONFIG_HOME -Recurse -Force
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:YASB_CONFIG_HOME\widgets\FrameWelcome\install-fonts.ps1"
        if ($LASTEXITCODE -eq 0) { break }
        if ($attempt -eq 3) { throw 'Font setup failed' }
        Start-Sleep -Seconds (5 * $attempt)
    }
    $settingsDir = Join-Path $env:LOCALAPPDATA 'YASB\data\ashbornxs.yasbelestia\FrameWelcome'
    New-Item -ItemType Directory -Force $settingsDir | Out-Null
    @{ seenVersion = 8; hideTaskbar = $false; virtualDesktops = $true; workspaceIcons = $true; windowManager = 'auto'; wiriWallpapersHotkey = 'alt+shift+b' } | ConvertTo-Json | Set-Content "$settingsDir\settings.json" -Encoding utf8
    $env:WIRI_CONFIG = Join-Path $folder 'config.kdl'
    @'
version "1.0"
binds {
    extend-defaults
}
layout {
    border { off; }
    focus-ring {
        width 2
        active-color "#7fc8ff"
        inactive-color "#404040"
    }
}
include optional=true "glazelia-colours.kdl"
'@ | Set-Content -Encoding utf8 $env:WIRI_CONFIG
    # Validate using Wiri's own parser, not a mock. Managed colours never change the user's config.
    $base = Get-Content $env:WIRI_CONFIG -Raw
    $colours = Join-Path $folder 'glazelia-colours.kdl'
    & "$PSScriptRoot/../matugen/wiri-colours.ps1" -ConfigPath $env:WIRI_CONFIG
    if (Test-Path $colours) { throw 'Native border colours must be opt-in' }
    $palettes = @(
        @{active='#112233'; inactive='#334455'; stack='#556677'}
        @{active='#778899'; inactive='#99aabb'; stack='#bbccdd'}
    )
    foreach ($palette in $palettes) {
        & "$PSScriptRoot/../matugen/wiri-colours.ps1" -ConfigPath $env:WIRI_CONFIG -Enabled -Colours $palette
        $generated = Get-Content $colours -Raw
        foreach ($colour in $palette.Values) {
            if (!$generated.Contains($colour)) { throw "Generated Wiri colours are missing $colour" }
        }
        & $ctl validate-config $env:WIRI_CONFIG
        if ($LASTEXITCODE) { throw 'Generated Wiri colours did not validate' }
        if ((Get-Content $env:WIRI_CONFIG -Raw) -ne $base -or $generated -match 'border\s*\{|\b(on|off|width)\b') { throw 'Wiri colour generation modified geometry/border settings' }
    }
    foreach ($colour in $palettes[0].Values) {
        if ($generated.Contains($colour)) { throw "Generated Wiri colours still contain $colour from the first palette" }
    }
    Write-Host 'PASS: Wiri replaces native colours on consecutive palette changes'
    & "$PSScriptRoot/../matugen/wiri-colours.ps1" -ConfigPath $env:WIRI_CONFIG
    if ((Get-Content $colours -Raw) -match 'layout') { throw 'Disabling colours did not restore static config' }
    # Test the actual workspace and control widgets, not a separate addon.
    $qmlPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameGlazeWM\FrameGlazeWM.qml'
    $qml = Get-Content $qmlPath -Raw
    $probe = @'
    Timer {
        interval: 250
        running: true
        repeat: true
        onTriggered: {
            FileStore.write("wiri-smoke.json", JSON.stringify({
                backend: WindowManagerStore.activeBackend, selected: WindowManagerStore.selected,
                visible: root.visible, connected: wiri.connected,
                overview: WindowManagerStore.overviewOpen, workspaces: root.workspaces,
                windows: Wiri.WiriStore.state.windows,
                stateError: Wiri.WiriStore.lastError, configRevision: Wiri.WiriStore.configRevision, configError: Wiri.WiriStore.configError,
                wallpaperKey: WindowManagerStore.wallpapersHotkey, sessionKey: WindowManagerStore.sessionHotkey
            }))
            const target = FileStore.read("wiri-switch-command.txt").trim()
            if (target) {
                FileStore.write("wiri-switch-command.txt", "")
                const row = root.workspaces.find(w => w.id === Number(target))
                if (row) root.switchTo(row.index)
            }
            const hwnd = FileStore.read("wiri-focus-command.txt").trim()
            if (hwnd) {
                FileStore.write("wiri-focus-command.txt", "")
                root.focusWindow(Number(hwnd))
            }
        }
    }
'@
    $qml.Insert($qml.LastIndexOf('}'), "`n$probe`n") | Set-Content $qmlPath -Encoding utf8
    $controlPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameGlazeWMControl\FrameGlazeWMControl.qml'
    $qml = Get-Content $controlPath -Raw
    $probe = @'
    Timer {
        interval: 250
        running: true
        repeat: true
        onTriggered: {
            FileStore.write("wiri-control.json", JSON.stringify({isWiri: control.isWiri,
                running: control.running, version: control.version, error: control.problem, installed: control.installed}))
            const a = FileStore.read("wiri-control-command.txt").trim()
            if (a && !command.running) {
                FileStore.write("wiri-control-command.txt", "")
                if (a === "start") control.startManager()
                else if (a === "quit") control.invoke(["quit"])
                else if (a === "reload") control.invoke(["reload-config"])
                else if (a === "overview") control.invoke(["action","toggle-overview"])
            }
        }
    }
'@
    $qml.Insert($qml.LastIndexOf('}'), "`n$probe`n") | Set-Content $controlPath -Encoding utf8
    # Starting YASB first proves detection does not depend on process startup order.
    Start-Process $yasb
    Wait-For 'four visible frame bars and auto-selected offline Wiri' {
        $p = Read-Probe
        (Get-BarCount) -ge 4 -and $p.selected -eq 'wiri' -and $p.backend -eq 'windows'
    } 90
    Send-Control 'start'
    Wait-For 'control panel starts real Wiri and the full theme receives snapshots' {
        $p = Read-Probe
        $p.backend -eq 'wiri' -and $p.connected -and $p.visible -and $p.workspaces.Count -ge 1
    } 90
    Wait-For 'old persisted Wiri wallpaper default migrates to Alt+B' {
        $p = Read-Probe
        $saved = Get-Content "$settingsDir\settings.json" -Raw | ConvertFrom-Json
        $p.wallpaperKey -eq 'alt+b' -and $p.sessionKey -eq 'alt+shift+p' -and $saved.wiriWallpapersHotkey -eq 'alt+b' -and $saved.wiriWallpaperShortcutMigrated
    }
    $fixturePath = Join-Path $env:RUNNER_TEMP 'wiri-test-window.ps1'
    @'
param([string]$Title)
Add-Type -AssemblyName System.Windows.Forms
$form = New-Object Windows.Forms.Form
$form.Text = $Title
$form.Size = New-Object Drawing.Size(640,480)
[Windows.Forms.Application]::Run($form)
'@ | Set-Content $fixturePath
    $fixture = Start-Process powershell.exe -ArgumentList "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$fixturePath`" -Title GlazeliaWiriTestWindow" -PassThru
    Wait-For 'Win32 window population and real native icon' {
        $p = Read-Probe
        $w = $p.windows | Where-Object title -eq 'GlazeliaWiriTestWindow' | Select-Object -First 1
        $p.workspaces | Where-Object { $_.active -and ($_.icons.hwnd -contains $w.id) -and $w.id }
    } 60
    # The second ordinary Win32 window receives focus; click the first window's
    # icon through the same method as the pill's TapHandler.
    $fixture2 = Start-Process powershell.exe -ArgumentList "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$fixturePath`" -Title GlazeliaWiriSecondWindow" -PassThru
    Wait-For 'two persistent windows in the active workspace' {
        $p = Read-Probe
        $first = $p.windows | Where-Object title -eq 'GlazeliaWiriTestWindow' | Select-Object -First 1
        $second = $p.windows | Where-Object title -eq 'GlazeliaWiriSecondWindow' | Select-Object -First 1
        $first -and $second -and $second.is_focused -and $p.workspaces.Where({ $_.active -and ($_.icons.hwnd -contains $first.id) }).Count -eq 1
    } 60
    $target = (Read-Probe).windows | Where-Object title -eq 'GlazeliaWiriTestWindow' | Select-Object -First 1
    Set-Content (Join-Path $env:YASB_CONFIG_HOME 'wiri-focus-command.txt') $target.id
    Wait-For 'workspace icon focus activates the correct Win32 HWND' {
        (Read-Probe).windows | Where-Object { $_.id -eq $target.id -and $_.is_focused }
    }
    Save-Probe 'connected'
    $p = Read-Probe
    if ($p.windows | Where-Object { $_.title -eq 'YasbBar' }) { throw 'Wiri must not tile YASB bars' }
    if ((Get-BarCount) -ne 4) { throw 'Wiri did not preserve frame bars' }
    $empty = $p.workspaces | Where-Object { !$_.active -and !$_.populated } | Select-Object -First 1
    if (!$empty) { throw 'Expected a dynamic empty Wiri workspace' }
    if ($empty.id -is [string]) { throw "Wiri workspace identity must remain numeric, got $($empty.id)" }
    Set-Content (Join-Path $env:YASB_CONFIG_HOME 'wiri-switch-command.txt') $empty.id
    Wait-For 'workspace pill switches the real Wiri workspace by exact ID' {
        $p = Read-Probe
        $p.workspaces | Where-Object { $_.active -and $_.id -eq $empty.id }
    }
    Set-Content (Join-Path $env:YASB_CONFIG_HOME 'wiri-switch-command.txt') $target.workspace_id
    Wait-For 'switch back reveals persistent windows and native icons' {
        $p = Read-Probe
        $p.workspaces | Where-Object { $_.active -and $_.id -eq $target.workspace_id -and ($_.icons.hwnd -contains $target.id) }
    }
    Send-Control 'overview'
    Wait-For 'overview event reaches the theme' { (Read-Probe).overview }
    Send-Control 'overview'
    Wait-For 'overview exit reaches the theme' { !(Read-Probe).overview }
    $revision = (Read-Probe).configRevision
    Send-Control 'reload'
    Wait-For 'reload config produces a real successful config_loaded event' {
        $p = Read-Probe
        $control = Get-Content "$env:YASB_CONFIG_HOME\wiri-control.json" -Raw | ConvertFrom-Json
        $p.configRevision -gt $revision -and !$p.configError -and !$control.error
    }
    Send-Control 'quit'
    Wait-For 'graceful quit clears stale Wiri state and falls back' {
        $p = Read-Probe
        !$p.connected -and $p.backend -eq 'windows' -and $p.windows.Count -eq 0
    } 60
    Save-Probe 'disconnected'
    Send-Control 'start'
    Wait-For 'automatic reconnection without restarting YASB' {
        $p = Read-Probe
        $p.connected -and $p.backend -eq 'wiri'
    } 90
    Save-Probe 'reconnected'
    $log = Get-Content "$env:YASB_CONFIG_HOME\yasb.log" -Raw
    if ($log -match 'Some widgets have errors|could not load.*using the built-in bar|uses the default theme, its theme could not load|Error loading config|Traceback \(most recent call last\)|(?:WiriStore|WiriWorkspaceList|WindowManagerStore|FrameGlazeWM(?:Control)?|FrameWelcome|ThemeSettings)\.(?:qml|js).*(Error:|is not a type|Cannot assign|is not defined|Type .* unavailable)') { throw 'YASB logged a widget failure' }
    Write-Host 'PASS: real Wiri 0.3.1 / YASB 3.0'
} finally {
    Get-ChildItem $env:YASB_CONFIG_HOME -Filter '*.json' -ErrorAction SilentlyContinue | Copy-Item -Destination $evidence -Force
    Get-ChildItem $env:YASB_CONFIG_HOME -Filter 'yasb.log*' -ErrorAction SilentlyContinue | Copy-Item -Destination $evidence -Force
    Get-ChildItem $evidence -Filter 'yasb.log*' | ForEach-Object { Get-Content $_.FullName -Tail 80 | Out-Host }
    if ($ctl) { & $ctl quit 2>$null }
    if ($yasbc -and (Test-Path $yasbc)) { & $yasbc stop 2>$null }
    foreach ($process in @($fixture, $fixture2)) { if ($process) { Stop-Process -Id $process.Id -ErrorAction SilentlyContinue } }
}
