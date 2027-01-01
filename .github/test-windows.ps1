$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$evidence = Join-Path $env:RUNNER_TEMP 'yasbelestia-evidence'
$env:YASB_CONFIG_HOME = Join-Path $env:RUNNER_TEMP 'yasbelestia-config'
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
    throw "Timed out: $description"
}
function Read-Probe {
    Get-Content (Join-Path $env:YASB_CONFIG_HOME 'windows-smoke.json') -Raw | ConvertFrom-Json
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
try {
    node "$PSScriptRoot/test-disks.cjs"
    if ($LASTEXITCODE) { throw 'Disk merge tests failed' }
    foreach ($test in Get-ChildItem -Path $PSScriptRoot -Filter 'test-lyrics*.cjs' -File) {
        node $test.FullName
        if ($LASTEXITCODE) { throw "Lyrics tests failed: $($test.Name)" }
    }
    python "$PSScriptRoot/../tests/test_lx_lyrics.py"
    if ($LASTEXITCODE) { throw 'LX lyrics cache tests failed' }
    foreach ($script in Get-ChildItem widgets -Filter '*.ps1' -Recurse) {
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$errors)
        if ($errors) { throw "$($script.Name) $errors" }
    }
    Install-ReleaseMsi 'amnweb/yasb' 'dev' 'yasb-dev-x64.msi'
    Install-ReleaseMsi 'glzr-io/glazewm' 'v3.10.1' 'standalone-glazewm-v3.10.1-x64.msi'
    $yasb = Join-Path $env:ProgramFiles 'YASB\yasb.exe'
    $yasbc = Join-Path $env:ProgramFiles 'YASB\yasbc.exe'
    $wm = Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\glazewm.exe'
    $wmcli = Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\cli\glazewm.exe'
    foreach ($exe in @($yasb,$yasbc,$wm,$wmcli)) {
        if (!(Test-Path $exe)) { throw "Executable missing: $exe" }
    }
    $version = & $yasbc --version | Out-String
    Write-Host $version
    if ($version -notmatch 'v3\.0\.\d+') { throw 'Expected YASB 3.0' }
    & $wmcli --version
    # Copy the real theme, not a minimal stand-in.
    Copy-Item config.yaml, manifest.json, changelog.json, layouts, matugen, themes, widgets -Destination $env:YASB_CONFIG_HOME -Recurse -Force
    if (!(Test-Path -LiteralPath "$env:YASB_CONFIG_HOME\widgets\Shared\vendor\NOTICE.md" -PathType Leaf)) {
        throw 'Missing third-party notices for the bundled lyrics modules'
    }
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:YASB_CONFIG_HOME\widgets\FrameWelcome\install-fonts.ps1"
        if ($LASTEXITCODE -eq 0) { break }
        if ($attempt -eq 3) { throw 'Font setup failed after three attempts' }
        Start-Sleep -Seconds (5 * $attempt)
    }
    $settingsDir = Join-Path $env:LOCALAPPDATA 'YASB\data\ashbornxs.yasbelestia\FrameWelcome'
    New-Item -ItemType Directory -Force $settingsDir | Out-Null
    @{ seenVersion = 8; hideTaskbar = $false; virtualDesktops = $true; workspaceIcons = $true } | ConvertTo-Json | Set-Content "$settingsDir\settings.json" -Encoding utf8
    $wmConfig = Join-Path $env:RUNNER_TEMP 'glazewm-test.yaml'
    $env:GLAZEWM_CONFIG_PATH = $wmConfig
    @'
general:
  startup_commands: []
  shutdown_commands: []
  cursor_jump:
    enabled: false
workspaces:
  - name: '1'
    bind_to_monitor: 0
    keep_alive: true
  - name: '2'
    bind_to_monitor: 0
    keep_alive: true
window_rules:
  - commands: ['ignore']
    match:
      - window_process: { equals: 'yasb' }
'@ | Set-Content $wmConfig -Encoding utf8
    # Only the test copy gains an observer. It exercises the production switchTo()
    # and reads GlazeWM's real model, not the optimistic activeIndex animation.
    $qmlPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameGlazeWM\FrameGlazeWM.qml'
    $qml = Get-Content $qmlPath -Raw
    $probe = @'
    Timer {
        interval: 500
        running: true
        repeat: true
        property int phase: 0
        onTriggered: {
            const active = glazewm.workspaces.find(w => w.displayed)
            const target = root.workspaces.find(w => w.id === "2")
            if (phase === 0 && glazewm.connected && active?.name === "1" && target && root.visible) {
                root.switchTo(target.index)
                phase = 1
            } else if (phase === 1 && glazewm.connected && active?.name === "2") {
                phase = 2
            } else if (phase === 2 && !glazewm.connected) {
                phase = 3
            } else if (phase === 3 && glazewm.connected && glazewm.workspaces.length >= 2) {
                phase = 4
            }
            FileStore.write("windows-smoke.json", JSON.stringify({
                phase: phase, tiling: root.tiling, connected: glazewm.connected,
                shown: root.shown, visible: root.visible, count: glazewm.workspaces.length,
                active: active?.name ?? "", workspaces: root.workspaces
            }))
        }
    }
'@
    $end = $qml.LastIndexOf('}')
    $qml.Insert($end, "`n$probe`n") | Set-Content $qmlPath -Encoding utf8
    $controlPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameGlazeWMControl\FrameGlazeWMControl.qml'
    $controlQml = Get-Content $controlPath -Raw
    $controlProbe = @'
    Timer {
        interval: 500
        running: true
        repeat: true
        property int phase: 0
        property string targetDirection: ""
        onTriggered: {
            let workspacePhase = 0
            try { workspacePhase = JSON.parse(FileStore.read("windows-smoke.json")).phase } catch (e) {}
            if (phase === 0 && workspacePhase === 2 && control.running && control.visible
                && control.version !== "" && control.paused === false && control.direction !== "") {
                targetDirection = control.direction === "horizontal" ? "vertical" : "horizontal"
                control.invoke(["command", "set-tiling-direction", targetDirection])
                phase = 1
            } else if (phase === 1 && control.direction === targetDirection && !command.running && !control.problem) {
                control.invoke(["command", "wm-toggle-pause"])
                phase = 2
            } else if (phase === 2 && control.paused === true && !command.running && !control.problem) {
                control.invoke(["command", "wm-toggle-pause"])
                phase = 3
            } else if (phase === 3 && control.paused === false && !command.running && !control.problem) {
                control.invoke(["command", "wm-reload-config"])
                phase = 4
            } else if (phase === 4 && !command.running && !control.problem) {
                phase = 5
            } else if (phase === 5 && FileStore.exists("control-exit")) {
                control.invoke(["command", "wm-exit"])
                phase = 6
            } else if (phase === 6 && !control.running && !command.running && FileStore.exists("control-start")) {
                control.startManager()
                phase = 7
            } else if (phase === 7 && control.running && !command.running && !control.problem) {
                phase = 8
            }
            FileStore.write("control-smoke.json", JSON.stringify({
                phase: phase, direction: control.direction, targetDirection: targetDirection,
                running: control.running, paused: control.paused, version: control.version,
                visible: control.visible, problem: control.problem
            }))
        }
    }
'@
    $controlQml.Insert($controlQml.LastIndexOf('}'), "`n$controlProbe`n") | Set-Content $controlPath -Encoding utf8
    $utilitiesPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameUtilities\FrameUtilities.qml'
    $utilitiesQml = Get-Content $utilitiesPath -Raw
    # Only the test copy gets a fixed long update model, after the other runtime checks finish.
    $utilitiesQml = $utilitiesQml.Replace(
        'readonly property var packageUpdates: inventory ? updates.updates.filter(update => managedUpdate(update)) : []',
        'readonly property var packageUpdates: scrollTest ? Array.from({length: 12}, (_, i) => ({source: "winget", id: "Test.Package" + i, name: "Test package " + (i + 1), installedVersion: "1", availableVersion: "2"})) : (inventory ? updates.updates.filter(update => managedUpdate(update)) : [])')
    $utilitiesProbe = @'
    property bool scrollTest: false
    Timer {
        interval: 500
        running: true
        repeat: true
        property bool scrolled: false
        onTriggered: {
            FileStore.write("updates-smoke.json", JSON.stringify({
                windowsDisabled: !updates.windowsUpdate,
                dataPath: ThemeSettings.dataFolder.file("settings.json"),
                inventoryReady: !!utilities.inventory,
                inventoryError: inventoryCheck.error,
                scriptPath: utilities.updateScript
            }))
            if (!FileStore.exists("updates-scroll-start"))
                return
            if (!utilities.scrollTest) {
                utilities.scrollTest = true
                updatesColumn.open = true
                drawer.open(true)
                return
            }
            if (!scrolled && packageRepeater.count === 12 && updateList.contentHeight > updateList.height
                    && updateList.height > 0) {
                updateList.flick(0, -3000)
                scrolled = true
            }
            const last = packageRepeater.itemAt(packageRepeater.count - 1)
            const lastBottom = last ? last.mapToItem(updateList, 0, last.height).y : -1
            FileStore.write("updates-scroll.json", JSON.stringify({
                count: packageRepeater.count, height: updateList.height, contentHeight: updateList.contentHeight,
                contentY: updateList.contentY, lastBottom: lastBottom, moving: updateList.moving,
                scrollbarSize: updateScrollbar.size, allVisible: updateAllButton.visible, allLabel: allLabel.text
            }))
        }
    }
'@
    $utilitiesQml.Insert($utilitiesQml.LastIndexOf('}'), "`n$utilitiesProbe`n") | Set-Content $utilitiesPath -Encoding utf8
    # Exercise the actual status popout and utilities drawer against their shared native Wi-Fi service.
    $statusPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameStatus\FrameStatus.qml'
    $statusQml = Get-Content $statusPath -Raw
    $statusProbe = @'
    // Keep the real native monitor and test the status calculation with synthetic device rows.
    Timer {
        running: true
        interval: 1500
        onTriggered: {
            const devices = [
                {kind: "mouse", online: true, percent: 78, level: "good", charging: true},
                {kind: "keyboard", online: false, percent: 1, level: "critical"},
                {kind: "headset", online: true, percent: 12, level: "low"},
                {kind: "mouse", online: true, percent: -1}
            ]
            const summary = statusIcons.summarizeLogitech(devices)
            FileStore.write("logitech-smoke.json", JSON.stringify({
                nativeReady: logitech.devices.count >= 0, defaultPercent: ThemeSettings.logitechDisplay === "percent",
                lowest: summary.lowest, state: summary.worst
            }))
        }
    }
    property Window stackingFixture: Window {
        title: "Glazelia CI stacking fixture"
        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
        x: statusIcons.bar.x + statusIcons.bar.width
        y: statusIcons.bar.y
        width: 400
        height: 600
        color: "#222222"
    }
    Timer {
        interval: 300
        running: true
        repeat: true
        property int phase: 0
        onTriggered: {
            const panel = statusIcons.bar.popout
            const count = Object.keys(WifiStore.consumers).length
            if (!FileStore.exists("panel-regressions-start"))
                return
            if (phase === 0 && !wifi.watching && count === 0) {
                // First show and hide the real popout, then place another topmost window above it.
                panel.title = "Glazelia CI hover panel"
                panel.hoveredWidget = networkPart
                phase = 1
            } else if (phase === 1 && panel.visible && wifi.watching && count === 1) {
                panel.hoveredWidget = null
                panel.close()
                phase = 2
            } else if (phase === 2 && !panel.visible && !wifi.watching && count === 0) {
                stackingFixture.show()
                stackingFixture.raise()
                phase = 3
            } else if (phase === 3 && stackingFixture.visible) {
                panel.hoveredWidget = networkPart
                phase = 4
            } else if (phase === 4 && panel.visible && wifi.watching && count === 1) {
                FileStore.write("wifi-status-open.json", JSON.stringify({
                    shared: wifi === WifiStore.wifi, watching: wifi.watching, count,
                    visible: panel.visible, acceptsFocus: !(panel.flags & Qt.WindowDoesNotAcceptFocus),
                    available: wifi.available
                }))
                phase = 5
            } else if (phase === 5 && count === 2 && wifi.watching && FileStore.exists("wifi-status-close")) {
                FileStore.write("wifi-both-open.json", JSON.stringify({watching: wifi.watching, count}))
                panel.hoveredWidget = null
                panel.close()
                stackingFixture.hide()
                phase = 6
            } else if (phase === 6 && !panel.visible && count === 1 && wifi.watching) {
                FileStore.write("wifi-status-closed.json", JSON.stringify({watching: wifi.watching, count}))
                phase = 7
            }
        }
    }
'@
    $statusQml.Insert($statusQml.LastIndexOf('}'), "`n$statusProbe`n") | Set-Content $statusPath -Encoding utf8
    $utilitiesQml = Get-Content $utilitiesPath -Raw
    $wifiProbe = @'
    Timer {
        interval: 300
        running: true
        repeat: true
        property int phase: 0
        onTriggered: {
            if (!FileStore.exists("wifi-utilities-start"))
                return
            const count = Object.keys(WifiStore.consumers).length
            if (phase === 0 && wifi.watching && count === 1) {
                drawer.open(true)
                phase = 1
            } else if (phase === 1 && drawer.visible && wifi.watching && count === 2) {
                FileStore.write("wifi-utilities-open.json", JSON.stringify({
                    shared: wifi === WifiStore.wifi, watching: wifi.watching,
                    tiles: tilePages.perPage, recycleBin: !!bin.item
                }))
                phase = 2
            } else if (phase === 2 && FileStore.exists("wifi-utilities-close") && count === 1) {
                drawer.close()
                phase = 3
            } else if (phase === 3 && !drawer.visible && !wifi.watching && count === 0) {
                FileStore.write("wifi-all-closed.json", JSON.stringify({watching: wifi.watching, count}))
                phase = 4
            }
        }
    }
'@
    $utilitiesQml.Insert($utilitiesQml.LastIndexOf('}'), "`n$wifiProbe`n") | Set-Content $utilitiesPath -Encoding utf8
    # A deterministic picture in the test copy makes the real mask layer render even without a profile photo.
    '<svg xmlns="http://www.w3.org/2000/svg" width="192" height="192"><rect width="192" height="192" fill="white"/></svg>' |
        Set-Content "$env:YASB_CONFIG_HOME\ci-avatar.svg" -Encoding utf8
    $powerPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FramePowerMenu\FramePowerMenu.qml'
    $powerQml = (Get-Content $powerPath -Raw).Replace('source: user.picture', 'source: Qt.resolvedUrl("../../ci-avatar.svg")')
    $powerQml = $powerQml.Replace('layer.enabled: visible', "id: avatarLayer`n                                layer.enabled: visible")
    $powerProbe = @'
            Timer {
                interval: 300
                running: true
                repeat: true
                property bool captured: false
                onTriggered: {
                    if (captured || picture.status !== Image.Ready || !avatarLayer.visible || window.reveal < .99)
                        return
                    captured = true
                    avatar.grabToImage(result => {
                        FileStore.write("avatar-smoke.json", JSON.stringify({
                            rendered: String(result.url).length > 0, fit: window.fit,
                            avatarWidth: avatar.width, avatarHeight: avatar.height,
                            textureWidth: avatarLayer.layer.textureSize.width, textureHeight: avatarLayer.layer.textureSize.height,
                            maskWidth: circle.layer.textureSize.width, maskHeight: circle.layer.textureSize.height,
                            smooth: avatarLayer.layer.smooth
                        }))
                        window.dismiss("")
                    })
                }
            }
'@
    $powerQml = $powerQml.Replace('property real reveal: 0', "property real reveal: 0`n$powerProbe")
    $powerStart = @'
    Timer {
        interval: 300
        running: true
        repeat: true
        property bool tested: false
        onTriggered: if (!tested && FileStore.exists("avatar-start")) {
            tested = true
            powerMenu.open()
        }
    }
'@
    $powerQml.Insert($powerQml.LastIndexOf('}'), "`n$powerStart`n") | Set-Content $powerPath -Encoding utf8
    # Verify real QML singletons with the actual desktop overlay and dashboard.
    if (Test-Path "$env:YASB_CONFIG_HOME\widgets\Shared\MediaStore.qml") {
        $desktopPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameDesktop\FrameDesktop.qml'
        $desktopImports = @'
import Yasb.Bar
import Yasb
import "../Shared/LyricsTiming.js" as Timing
import "../Shared/LyricsCodec.mjs" as Codec
import "../Shared/LyricsNative.js" as Native
'@
        $desktopQml = (Get-Content $desktopPath -Raw).Replace('import Yasb.Bar', $desktopImports)
        $qrc = (Get-Content "$PSScriptRoot/fixtures/lyrics.qrc.hex" -Raw).Trim() | ConvertTo-Json
        $krc = (Get-Content "$PSScriptRoot/fixtures/lyrics.krc.base64" -Raw).Trim() | ConvertTo-Json
        $desktopProbe = @"
    Timer {
        interval: 500
        running: true
        repeat: true
        readonly property bool validQrc: checkNative(Native.parseQrc(Codec.qrc($qrc)))
        readonly property bool validKrc: checkNative(Native.parseKrc(Codec.krc($krc)))
        function checkNative(track) {
            const rows = Timing.prepare(track.lines, [], 90)
            return rows.length === 2 && rows.every(row => !row.estimated)
                && rows[0].words === "甲乙" && rows[0].units[1]?.start === .4
                && rows[1].words === "丙丁" && rows[1].units[1]?.start === .25
        }
        onTriggered: {
            const overlay = overlayLoader.item
            if (!overlay)
                return
            const lines = LyricsStore.parseLrc("[offset:100]\n[00:01.00]<00:01.00>one<00:01.40>two\n[00:03.00]three")
            const display = Timing.prepare(lines, [], 6)
            const cues = LyricsStore.parseLrc("[00:01]<00:01>A B C D\n[00:03]A B C D[00:03.5]\n[00:05]<0,500>A B C D")
            const estimated = Timing.prepare(cues, [], 8)
            const yrc = LyricsStore.parseYrc("[1000,600](1000,1000,0)A B C D")
            const single = Timing.prepare(yrc, [], 6)[0]
            const track = LyricsStore.neteaseTracks({
                lrc: { lyric: "[00:03]fallback" },
                yrc: { lyric: "[3000,2500](3000,1000,0)one (4100,1400,0)two" }
            })
            FileStore.write("desktop-smoke.json", JSON.stringify({
                visible: overlay.visible, sharedPlayer: overlay.player === MediaStore.player,
                sharedCpu: overlay.processor !== null && overlay.processor === MonitorStore.cpu,
                sharedGpu: overlay.graphics !== null && overlay.graphics === MonitorStore.gpu,
                sharedMemory: overlay.memory !== null && overlay.memory === MonitorStore.memory,
                desktopDemand: MonitorStore.desktopActive,
                cpuInterval: MonitorStore.cpu?.updateInterval ?? 0,
                gpuInterval: MonitorStore.gpu?.updateInterval ?? 0,
                qrc: validQrc, krc: validKrc,
                parser: lines.length === 2 && Math.abs(lines[0].at - 1.1) < .001
                    && lines[0].characterUnits.length === 2 && lines[0].words === "onetwo"
                    && !display[0].estimated && display[0].units.length === 2
                    && display[1].estimated && display[1].units[0].end > 0
                    && LyricsStore.wordTimed(lines) && !LyricsStore.wordTimed(cues) && !LyricsStore.wordTimed(yrc)
                    && cues[0].characterUnits[0].end === .35
                    && estimated.length === 3 && estimated.every(line => line.estimated && line.units.length === 4)
                    && estimated[0].units[3].end > .35 && estimated[1].units[3].end === .5
                    && estimated[2].units[3].end === .5 && single.estimated && single.units[3].end === .6
                    && track?.lines[0]?.words === "one two"
                    && Math.abs(track.lines[0].timedUnits[1]?.start - 1.1) < .001
            }))
        }
    }
"@
        $desktopQml.Insert($desktopQml.LastIndexOf('}'), "`n$desktopProbe`n") | Set-Content $desktopPath -Encoding utf8
        $dashboardPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameDashboard\FrameDashboard.qml'
        $dashboardQml = Get-Content $dashboardPath -Raw
        $dashboardProbe = @'
    Timer {
        interval: 500
        running: true
        repeat: true
        property int phase: 0
        property var originalCpu: null
        property var originalGpu: null
        onTriggered: {
            if (!FileStore.exists("desktop-dashboard-start") || !MonitorStore.desktopActive)
                return
            if (phase === 0 && MonitorStore.cpu && MonitorStore.gpu) {
                originalCpu = MonitorStore.cpu
                originalGpu = MonitorStore.gpu
                dashboard.currentTab = 2
                dashboard.open(true)
                phase = 1
            } else if (phase === 1 && panel.visible && MonitorStore.dashboardActive
                       && MonitorStore.performanceActive && dashboard.nativeDrives.some(d => d.letter === "C" && d.total > 0)
                       && dashboard.drives?.disks?.length > 0
                       && MonitorStore.cpu.updateInterval === 1000 && MonitorStore.gpu.updateInterval === 2000) {
                const shared = monitors.item?.cpu === originalCpu && monitors.item?.gpu === originalGpu
                    && dashboard.player === MediaStore.player
                FileStore.write("dashboard-shared.json", JSON.stringify({ shared, active: true,
                    volumes: dashboard.nativeDrives.length, disks: dashboard.drives.disks.length }))
                dashboard.close()
                phase = 2
            } else if (phase === 2 && !panel.visible && !MonitorStore.dashboardActive
                       && !MonitorStore.performanceActive && !MonitorStore.disk.item && !MonitorStore.topology.active
                       && MonitorStore.cpu.updateInterval === 2000 && MonitorStore.gpu.updateInterval === 4000) {
                FileStore.write("dashboard-restored.json", JSON.stringify({
                    shared: MonitorStore.cpu === originalCpu && MonitorStore.gpu === originalGpu,
                    restored: true
                }))
                phase = 3
            }
        }
    }
'@
        $dashboardQml.Insert($dashboardQml.LastIndexOf('}'), "`n$dashboardProbe`n") | Set-Content $dashboardPath -Encoding utf8
    }
    # Exercise the native timer service and load the optional vinyl popout, even on a VM without a media session.
    $clockPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameClock\FrameClock.qml'
    $clockQml = Get-Content $clockPath -Raw
    $clockProbe = @'
    Timer {
        interval: 1500
        running: true
        onTriggered: {
            const find = () => alarmClock.timers.find(t => t.name === "Glazelia CI")
            alarmClock.runTimer(600, "Glazelia CI")
            const timer = find()
            if (!timer) return
            alarmClock.pauseTimer(timer.id)
            const paused = clock.timeLeft(find()) > 0 && find().endsAt === 0
            alarmClock.resumeTimer(timer.id)
            const resumed = find().endsAt > 0
            alarmClock.cancelTimer(timer.id)
            FileStore.write("clock-smoke.json", JSON.stringify({ paused, resumed, cancelled: !find() }))
        }
    }
'@
    $clockQml.Insert($clockQml.LastIndexOf('}'), "`n$clockProbe`n") | Set-Content $clockPath -Encoding utf8
    $mediaPath = Join-Path $env:YASB_CONFIG_HOME 'widgets\FrameMedia\FrameMedia.qml'
    $mediaQml = Get-Content $mediaPath -Raw
    $mediaProbe = @'
    Loader {
        sourceComponent: root.popout
        onLoaded: FileStore.write("media-smoke.json", JSON.stringify({
            shared: root.player === MediaStore.player, loaded: !!item, defaultOff: !ThemeSettings.mediaWidget
        }))
    }
'@
    $mediaQml.Insert($mediaQml.LastIndexOf('}'), "`n$mediaProbe`n") | Set-Content $mediaPath -Encoding utf8

    # Start the actual window manager, ensure its IPC endpoint answers, then run YASB.
    & $wmcli start --config $wmConfig
    if ($LASTEXITCODE -ne 0) { throw "GlazeWM start failed" }
    Wait-For 'GlazeWM IPC' { (Test-NetConnection 127.0.0.1 -Port 6123 -WarningAction SilentlyContinue).TcpTestSucceeded } 60
    $workspaces = & $wmcli query workspaces | Out-String
    Write-Host $workspaces
    if ($LASTEXITCODE -ne 0) { throw 'GlazeWM IPC query failed' }
    $wmState = $workspaces | ConvertFrom-Json
    if (!$wmState.success -or @($wmState.data.workspaces).Count -lt 2) { throw 'GlazeWM test fixture did not activate both workspaces' }
    & $wmcli command focus --workspace 1
    if ($LASTEXITCODE -ne 0) { throw 'Could not focus workspace 1' }
    $yasbProcess = Start-Process $yasb -PassThru
    Wait-For 'four visible YASB frame windows' { (Get-BarCount) -ge 4 } 90
    Wait-For 'GlazeWM model loaded and theme switchTo(2) confirmed by actual workspace event' {
        $p = Read-Probe
        $p.phase -eq 2 -and $p.connected -and $p.visible -and $p.count -ge 2 -and $p.active -eq '2'
    } 90
    Read-Probe | ConvertTo-Json -Depth 12 | Tee-Object -FilePath "$evidence\connected.json"
    & $wmcli query workspaces | Tee-Object -FilePath "$evidence\glazewm-workspaces.json"
    if ($LASTEXITCODE -ne 0) { throw 'GlazeWM IPC lost' }
    Wait-For 'control panel changes split direction, pauses, resumes and reloads GlazeWM' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\control-smoke.json" -Raw | ConvertFrom-Json
        $p.phase -eq 5 -and $p.running -and !$p.paused -and !$p.problem
    } 90
    Copy-Item "$env:YASB_CONFIG_HOME\control-smoke.json" "$evidence\control-actions.json"
    New-Item "$env:YASB_CONFIG_HOME\control-exit" -ItemType File | Out-Null
    Wait-For 'control panel exits GlazeWM and YASB disconnects' {
        $p = Read-Probe
        $p.phase -eq 3 -and !$p.connected -and !$p.tiling
    } 60
    Read-Probe | ConvertTo-Json -Depth 12 | Tee-Object -FilePath "$evidence\disconnected.json"
    New-Item "$env:YASB_CONFIG_HOME\control-start" -ItemType File | Out-Null
    Wait-For 'GlazeWM reconnects without restarting YASB' {
        $p = Read-Probe
        $p.phase -eq 4 -and $p.connected -and $p.count -ge 2 -and $p.visible
    } 90
    Read-Probe | ConvertTo-Json -Depth 12 | Tee-Object -FilePath "$evidence\reconnected.json"
    Wait-For 'control panel starts GlazeWM again' { (Get-Content "$env:YASB_CONFIG_HOME\control-smoke.json" -Raw | ConvertFrom-Json).phase -eq 8 } 60
    Copy-Item "$env:YASB_CONFIG_HOME\control-smoke.json" "$evidence\control-reconnected.json"
    Wait-For 'native timer pause, resume and cancellation' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\clock-smoke.json" -Raw | ConvertFrom-Json
        $p.paused -and $p.resumed -and $p.cancelled
    } 20
    Wait-For 'media popout loads with the shared player and defaults off' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\media-smoke.json" -Raw | ConvertFrom-Json
        $p.loaded -and $p.shared -and $p.defaultOff
    } 20
    Wait-For 'Logitech service loads and sample devices select the lowest known online charge' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\logitech-smoke.json" -Raw | ConvertFrom-Json
        $p.nativeReady -and $p.defaultPercent -and $p.lowest -eq 12 -and $p.state -eq 'low'
    } 20
    Wait-For 'update panel loads, disables Windows Update, and preserves the data namespace' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\updates-smoke.json" -Raw | ConvertFrom-Json
        $p.windowsDisabled -and $p.inventoryReady -and !$p.inventoryError -and
            $p.dataPath -match 'ashbornxs\.yasbelestia[\\/]FrameWelcome[\\/]settings\.json$' -and (Test-Path $p.scriptPath)
    } 90
    Copy-Item "$env:YASB_CONFIG_HOME\updates-smoke.json" "$evidence\updates-smoke.json"
    if (Test-Path "$env:YASB_CONFIG_HOME\widgets\Shared\MediaStore.qml") {
        Wait-For 'Desktop overlay uses shared media, CPU, RAM and GPU and parses timed lyrics' {
            $p = Get-Content "$env:YASB_CONFIG_HOME\desktop-smoke.json" -Raw | ConvertFrom-Json
            $p.visible -and $p.sharedPlayer -and $p.sharedCpu -and $p.sharedGpu -and
                $p.sharedMemory -and $p.desktopDemand -and $p.parser -and $p.qrc -and $p.krc
        } 90
        New-Item "$env:YASB_CONFIG_HOME\desktop-dashboard-start" -ItemType File | Out-Null
        Wait-For 'Dashboard shares monitors, reads native C drive and enumerates physical disks' {
            $p = Get-Content "$env:YASB_CONFIG_HOME\dashboard-shared.json" -Raw | ConvertFrom-Json
            $p.shared -and $p.active -and $p.volumes -gt 0 -and $p.disks -gt 0
        } 45
        Wait-For 'Desktop monitor instances survive Dashboard closure with restored intervals' {
            $p = Get-Content "$env:YASB_CONFIG_HOME\dashboard-restored.json" -Raw | ConvertFrom-Json
            $p.shared -and $p.restored
        } 45
    }
    New-Item "$env:YASB_CONFIG_HOME\panel-regressions-start" -ItemType File | Out-Null
    Wait-For 'network popout enables shared native Wi-Fi monitoring' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\wifi-status-open.json" -Raw | ConvertFrom-Json
        $p.shared -and $p.watching -and $p.count -eq 1 -and $p.visible -and !$p.acceptsFocus
    } 45
    Wait-For 'reopened non-activating hover panel is above another real topmost window' {
        [BarCheck]::Above('Glazelia CI hover panel', 'Glazelia CI stacking fixture')
    } 20
    New-Item "$env:YASB_CONFIG_HOME\wifi-utilities-start" -ItemType File | Out-Null
    Wait-For 'both panels use the same Wi-Fi instance concurrently' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\wifi-utilities-open.json" -Raw | ConvertFrom-Json
        $p.shared -and $p.watching -and $p.tiles -eq 8 -and $p.recycleBin
    } 45
    New-Item "$env:YASB_CONFIG_HOME\wifi-status-close" -ItemType File | Out-Null
    Wait-For 'closing status keeps Wi-Fi monitoring active for utilities' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\wifi-status-closed.json" -Raw | ConvertFrom-Json
        $p.watching -and $p.count -eq 1
    } 45
    New-Item "$env:YASB_CONFIG_HOME\wifi-utilities-close" -ItemType File | Out-Null
    Wait-For 'closing both panels stops Wi-Fi monitoring' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\wifi-all-closed.json" -Raw | ConvertFrom-Json
        !$p.watching -and $p.count -eq 0
    } 45
    New-Item "$env:YASB_CONFIG_HOME\avatar-start" -ItemType File | Out-Null
    Wait-For 'power-menu avatar and circular mask render with doubled texture resolution' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\avatar-smoke.json" -Raw | ConvertFrom-Json
        $p.rendered -and $p.smooth -and $p.avatarWidth -gt 0 -and $p.avatarHeight -gt 0 -and
            $p.textureWidth -eq (2 * $p.avatarWidth) -and $p.textureHeight -eq (2 * $p.avatarHeight) -and
            $p.maskWidth -eq $p.textureWidth -and $p.maskHeight -eq $p.textureHeight
    } 45
    New-Item "$env:YASB_CONFIG_HOME\updates-scroll-start" -ItemType File | Out-Null
    Wait-For 'all twelve updates are reachable by scrolling while Update all remains visible' {
        $p = Get-Content "$env:YASB_CONFIG_HOME\updates-scroll.json" -Raw | ConvertFrom-Json
        $p.count -eq 12 -and $p.height -gt 0 -and $p.contentHeight -gt $p.height -and
            $p.scrollbarSize -lt 1 -and $p.contentY -gt 0 -and !$p.moving -and
            $p.lastBottom -le ($p.height + 2) -and $p.lastBottom -gt 0 -and $p.allVisible -and $p.allLabel -match '12'
    } 60
    Copy-Item "$env:YASB_CONFIG_HOME\updates-scroll.json" "$evidence\updates-scroll.json"
    if ($yasbProcess.HasExited) { throw 'YASB process exited' }
    $log = Get-Content "$env:YASB_CONFIG_HOME\yasb.log" -Raw
    # Hyper-V runner does not implement the NetworkUsage history COM API.
    # YASB catches it and keeps live counters. Ignore only this exact handled stack.
    $unsupportedHistory = '(?m)^.*\[ERROR\].*Could not read Windows usage history\.\r?\nTraceback \(most recent call last\):\r?\n[^\r\n]*core[\\/]utils[\\/]worker\.py[^\r\n]*\r?\n[^\r\n]*network_traffic[\\/]monitor\.py[^\r\n]*\r?\n[^\r\n]*network_traffic[\\/]usage\.py[^\r\n]*\r?\n[^\r\n]*network_traffic[\\/]usage\.py[^\r\n]*\r?\nOSError: \[WinError -2147467263\] Not implemented\r?$'
    if ($log -match $unsupportedHistory) {
        Write-Host 'NOTE: Runner does not implement Windows network usage history; live monitor remains active.'
        $log = [regex]::Replace($log, $unsupportedHistory, '')
    }
    if ($log -match 'Some widgets have errors|could not load.*using the built-in bar|uses the default theme, its theme could not load|Error loading config|Traceback \(most recent call last\)') {
        throw 'YASB logged a theme/widget load failure'
    }
    $workspaceErrors = Select-String -Path "$env:YASB_CONFIG_HOME\yasb.log" -Pattern '(?:FrameGlazeWM(?:Control)?|FrameUtilities|FrameStatus|FramePowerMenu|Popout|WifiStore|WifiDemand|FrameDashboard|OverviewPage|PerformancePage|MediaPage|FrameDesktop|DesktopOverlay|MediaStore|MonitorStore|Lyrics\w+|Shared[\\/]vendor[\\/][\w.-]+|CloudLyrics|CloudLyricsLayout|RuntimeStore|WindowManagerStore|WiriStore|WiriWorkspaceList|FrameMedia|FrameClock|FrameDrawer|FrameWallpaperSync|FrameWallpapers|FrameWelcome|ThemeSettings|DiskMetrics)\.(?:qml|m?js)\b.*(Error:|is not a type|Cannot assign|is not defined|\bunavailable\b|No such file|File not found)'
    if ($workspaceErrors) { $workspaceErrors | Out-Host; throw 'Theme widget emitted QML errors' }
    Write-Host 'PASS: real YASB 3.0 and GlazeWM integration'
} finally {
    Get-ChildItem $env:YASB_CONFIG_HOME -Filter 'yasb.log*' -ErrorAction SilentlyContinue | Copy-Item -Destination $evidence -Force
    foreach ($probeFile in @("clock-smoke.json", "media-smoke.json", "logitech-smoke.json", "windows-smoke.json", "control-smoke.json", "updates-smoke.json", "updates-scroll.json", "desktop-smoke.json", "dashboard-shared.json", "dashboard-restored.json", "wifi-status-open.json", "wifi-utilities-open.json", "wifi-both-open.json", "wifi-status-closed.json", "wifi-all-closed.json", "avatar-smoke.json")) {
        if (Test-Path "$env:YASB_CONFIG_HOME\$probeFile") { Copy-Item "$env:YASB_CONFIG_HOME\$probeFile" $evidence -Force }
    }
    Get-ChildItem $evidence -Filter 'yasb.log*' | ForEach-Object { Get-Content $_.FullName -Tail 80 | Out-Host }
    if ($yasbc -and (Test-Path $yasbc)) { & $yasbc stop 2>$null }
    if ($wmcli -and (Test-Path $wmcli)) { & $wmcli command wm-exit 2>$null }
}
