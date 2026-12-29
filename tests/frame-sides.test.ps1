# Exercise the real geometry and z-order rules without starting the watcher or moving windows.
$ErrorActionPreference = 'Stop'
$watch = Join-Path $PSScriptRoot '..\widgets\FrameWallpaperSync\wallpaper-watch.ps1'
$source = [regex]::Match([IO.File]::ReadAllText($watch), '(?s)Add-Type @"\r?\n(.+?)\r?\n"@')
if (!$source.Success) { throw 'Missing wallpaper watcher source' }
Add-Type -TypeDefinition $source.Groups[1].Value

function New-TestRect([int]$x, [int]$y, [int]$w, [int]$h) {
    [WallRect]@{ Left=$x; Top=$y; Right=($x+$w); Bottom=($y+$h) }
}
foreach ($x in 0, -2048) {
    $m = New-TestRect $x 0 2048 1152
    foreach ($case in @(
        @(0,0,85,1152,1), @(2001,0,47,1152,2), @(0,0,2048,10,4), @(0,1142,2048,10,8),
        @(0,0,2048,1152,0), @(2035,20,996,1100,0), @(2001,550,47,160,0), @(2048,0,85,1152,0)
    )) {
        $r = New-TestRect ($x+$case[0]) $case[1] $case[2] $case[3]
        if ([Foreground]::Edge($r,$m) -ne $case[4]) { throw "Unexpected frame edge at $x for $case" }
    }
    foreach ($case in @(
        @(0,0,2048,1152,$true), @(-8,-8,2064,1168,$true),
        @(1,0,2048,1152,$false), @(0,1,2048,1152,$false),
        @(-1,0,2048,1152,$false), @(0,-1,2048,1152,$false),
        @(85,10,1916,1132,$false), @(2035,20,996,1100,$false)
    )) {
        $r = New-TestRect ($x+$case[0]) $case[1] $case[2] $case[3]
        if ([Foreground]::Covers($r,$m) -ne $case[4]) { throw "Unexpected screen coverage at $x for $case" }
    }
}

# Physical window bounds measured at 125%. Only Qt bar placement gets a rounding allowance.
$m = New-TestRect 0 0 2560 1440
foreach ($case in @(
    @(0,1428,2560,13,8), @(0,1428,2560,14,0), @(2501,0,60,1440,2),
    @(0,0,106,1439,1), @(0,0,2559,13,4), @(0,0,2558,13,0)
)) {
    $r = New-TestRect $case[0] $case[1] $case[2] $case[3]
    if ([Foreground]::Edge($r,$m) -ne $case[4]) { throw "Unexpected scaled frame edge for $case" }
}
if ([Foreground]::Covers((New-TestRect 0 0 2560 1439),$m)) { throw 'Accepted a short foreground window' }

# Keep the same state across events. Compare every call, independent of enumeration order.
$state = [FrameState]::new()
function Assert-Update([string]$name, [IntPtr[]]$bars, [int[]]$lowered = @(), [int[]]$restored = @(), [int]$fail = 0, [int]$failRestore = 0) {
    $down = [System.Collections.Generic.List[int]]::new()
    $up = [System.Collections.Generic.List[int]]::new()
    $change = [Func[IntPtr,bool,bool]]{
        param([IntPtr]$hwnd, [bool]$lower)
        $id = $hwnd.ToInt32()
        if ($lower) { $down.Add($id) } else { $up.Add($id) }
        if ($lower) { return $id -ne $fail }
        return $id -ne $failRestore
    }
    $state.Update($bars, $change)
    if ((($down | Sort-Object) -join ',') -ne ($lowered -join ',') -or
        (($up | Sort-Object) -join ',') -ne ($restored -join ',')) {
        throw "$name expected lower=[$lowered] restore=[$restored], got lower=[$down] restore=[$up]"
    }
}

$primary = 11,12,13,14
$secondary = 21,22,23,24
$reloaded = 31,32,33,34
Assert-Update 'Ordinary window' @()
Assert-Update 'Shell notification while the foreground is still windowed' @()
Assert-Update 'Enter fullscreen' $primary -lowered $primary
Assert-Update 'Repeated fullscreen event' $primary
Assert-Update 'Move to another screen' $secondary -lowered $secondary -restored $primary
Assert-Update 'Reload bars' $reloaded -lowered $reloaded -restored $secondary
Assert-Update 'Exit fullscreen' @() -restored $reloaded
Assert-Update 'Repeated exit' @()
Assert-Update 'One bar refuses to lower' $primary -lowered $primary -fail 13
Assert-Update 'Restore only successful changes' @() -restored 11,12,14

Assert-Update 'Enter again' $primary -lowered $primary
Assert-Update 'A restore fails' @() -restored $primary -failRestore 11
Assert-Update 'Retry just that bar on the next event' @() -restored 11
Assert-Update 'All bars restored' @()

# Let one fullscreen handler own all four bars while YASB reserves the work area.
$config = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\config.yaml'))
foreach ($edge in 'left','top','right','bottom') {
    $frame = [regex]::Match($config, "(?ms)^  frame-$($edge):[^\n]*\n(.*?)(?=^  [\w-]+:|\z)")
    if (!$frame.Success) { throw "Missing frame-$edge" }
    foreach ($setting in 'hide_on_fullscreen: false','always_on_top: true','reserve_space: true') {
        if ($frame.Groups[1].Value -cnotmatch "(?m)^    $setting[ \t]*(?:#.*)?\r?$") {
            throw "Expected $setting on frame-$edge"
        }
    }
}
"Frame geometry, fullscreen transitions and bar configuration passed."
