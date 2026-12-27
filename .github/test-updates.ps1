$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script = Join-Path $PSScriptRoot '../widgets/FrameUtilities/updates.ps1'
. $script -Mode Library
function Assert($Condition, $Description) {
    if (!$Condition) { throw "FAIL: $Description" }
    Write-Host "PASS: $Description"
}
$fixture = Join-Path $env:RUNNER_TEMP 'update-fixture'
$env:SCOOP = Join-Path $fixture 'scoop'
$env:SCOOP_GLOBAL = Join-Path $fixture 'global'
$env:XDG_CONFIG_HOME = Join-Path $fixture 'config'
function Add-Fixture($Id, $Bucket, $InstalledAdmin, $LatestAdmin, $Global = $false, $Held = $false) {
    $root = if ($Global) { $env:SCOOP_GLOBAL } else { $env:SCOOP }
    $app = Join-Path $root "apps/$Id/current"
    $bucketPath = Join-Path $env:SCOOP "buckets/$Bucket/bucket/a"
    New-Item -ItemType Directory -Force $app, $bucketPath | Out-Null
    @{bucket=$Bucket;hold=$Held} | ConvertTo-Json | Set-Content "$app/install.json"
    @{version='1';admin=$InstalledAdmin;shortcuts=@(,@('sample.exe','Example Alias'))} | ConvertTo-Json -Depth 5 | Set-Content "$app/manifest.json"
    @{version='2';admin=$LatestAdmin} | ConvertTo-Json | Set-Content "$bucketPath/$Id.json"
}
Add-Fixture 'ordinary' 'main' $false $false
Add-Fixture 'publisher.adminapp' 'margin' $false $true
Add-Fixture 'oldadmin' 'abyss' $true $false
Add-Fixture 'nonportable' 'noportable' $false $false
Add-Fixture 'globalapp' 'main' $false $false $true
Add-Fixture 'heldapp' 'main' $false $false $false $true
# Modern Scoop metadata names must also work.
Rename-Item (Join-Path $env:SCOOP 'apps/publisher.adminapp/current/install.json') 'scoop-install.json'
Rename-Item (Join-Path $env:SCOOP 'apps/publisher.adminapp/current/manifest.json') 'scoop-manifest.json'
$apps = @(Get-ScoopApps)
Assert ($apps.Count -eq 6) 'all installed Scoop apps, including those held and not outdated'
foreach ($id in 'publisher.adminapp','oldadmin','nonportable','globalapp') {
    Assert (($apps | Where-Object id -eq $id).admin) "elevation: $id"
}
Assert (-not ($apps | Where-Object id -eq 'ordinary').admin) 'normal Scoop app is not elevated'
Assert (($apps | Where-Object id -eq 'heldapp').held) 'held flag retained'
# Exercise actual Windows SQLite reader against a tracking-index fixture.
$db = Join-Path $fixture 'installed.db'
@'
import sqlite3, sys
with sqlite3.connect(sys.argv[1]) as db:
    db.executescript("""
    CREATE TABLE ids(id TEXT);
    CREATE TABLE versions(version TEXT);
    CREATE TABLE manifest(id INTEGER, version INTEGER);
    INSERT INTO ids VALUES ('Vendor.Ordinary'), ('Publisher.AdminApp'), ('Vendor.WingetOnly'), ('Vendor.HeldApp'), ('Vendor.DifferentIdentifier');
    INSERT INTO versions VALUES ('1'), ('2');
    INSERT INTO manifest VALUES (1, 1), (2, 1), (3, 2), (4, 1), (5, 1);
    """)
'@ | python - $db
if ($LASTEXITCODE -ne 0) { throw 'SQLite fixture initialization failed' }
# Initialize the same native reader without relying on the machine's existing database.
try { Get-WingetTracked | Out-Null } catch { Write-Host "Existing tracking catalog: $_" }
$records = @([YasbelestiaTracking]::Records($db) | ForEach-Object {
    $id, $version = $_ -split "`t", 2
    [pscustomobject]@{id=$id;version=$version}
})
Assert ($records.Count -eq 5) 'native winsqlite3 tracking reader'
$inventory = @{scoop=$apps;tracked=$records;trackingError=''}
Assert (Test-WingetOwner $inventory 'Vendor.WingetOnly' '2' 'WinGet Only') 'explicitly tracked version is eligible'
Assert (-not (Test-WingetOwner $inventory 'Vendor.WingetOnly' '1' 'WinGet Only')) 'version mismatch excluded'
Assert (-not (Test-WingetOwner $inventory 'Vendor.Manual' '1' 'Manual app')) 'untracked manual install excluded'
Assert (-not (Test-WingetOwner $inventory 'Vendor.Ordinary' '1' 'Ordinary')) 'Scoop priority on duplicate'
Assert (-not (Test-WingetOwner $inventory 'Publisher.AdminApp' '1' 'Other')) 'Scoop fully qualified name priority'
Assert (-not (Test-WingetOwner $inventory 'Vendor.HeldApp' '1' 'Held App')) 'held Scoop app still has priority'
Assert (-not (Test-WingetOwner $inventory 'Vendor.DifferentIdentifier' '1' 'Example Alias')) 'shortcut alias dedup'
$inventory.trackingError = 'unreadable'
Assert (-not (Test-WingetOwner $inventory 'Vendor.WingetOnly' '2' 'WinGet Only')) 'fail closed if tracking schema unavailable'
# Resolve real Windows executables, not a file named sudo or a PowerShell alias.
$elevationFixture = Join-Path $fixture 'elevation'
New-Item -ItemType Directory -Force $elevationFixture | Out-Null
$oldPath = $env:PATH
$env:PATH = $elevationFixture
try {
    Set-Content (Join-Path $elevationFixture 'sudo') 'not an executable'
    Copy-Item "$env:SystemRoot\System32\where.exe" (Join-Path $elevationFixture 'sudo.exe')
    Copy-Item "$env:SystemRoot\System32\where.exe" (Join-Path $elevationFixture 'gsudo.exe')
    Assert ((Resolve-ElevationExecutable) -eq (Join-Path $elevationFixture 'gsudo.exe')) 'prefer actual gsudo.exe over sudo.exe and bare shim'
    Remove-Item (Join-Path $elevationFixture 'gsudo.exe')
    Assert ((Resolve-ElevationExecutable) -eq (Join-Path $elevationFixture 'sudo.exe')) 'fallback to actual sudo.exe'
    Remove-Item (Join-Path $elevationFixture 'sudo.exe')
    Assert (!(Resolve-ElevationExecutable)) 'extensionless sudo is never launched'
    $shimDir = Join-Path $env:SCOOP 'shims'
    New-Item -ItemType Directory -Force $shimDir | Out-Null
    Copy-Item "$env:SystemRoot\System32\where.exe" (Join-Path $shimDir 'gsudo.exe')
    Assert ((Resolve-ElevationExecutable) -eq (Join-Path $shimDir 'gsudo.exe')) 'find gsudo in Scoop shims with stale PATH'
    Remove-Item (Join-Path $shimDir 'gsudo.exe')
} finally { $env:PATH = $oldPath }

# Capture the commands without running installers or accepting UAC in a headless session.
$originalResolver = ${function:Resolve-ElevationExecutable}
$originalElevated = ${function:Invoke-ElevatedScoop}
function Resolve-ElevationExecutable { 'gsudo.exe' }
function Invoke-ElevatedScoop($Executable, $Arguments) { $script:invocations += "$Executable $Arguments" }
function scoop { $script:invocations += "scoop $args" }
$script:invocations = @()
foreach ($id in 'ordinary','publisher.adminapp','oldadmin','nonportable','globalapp') {
    Invoke-ScoopUpdate ($apps | Where-Object id -eq $id)
}
Assert (($invocations -join ';') -eq 'scoop update ordinary;gsudo.exe update publisher.adminapp;gsudo.exe update oldadmin;gsudo.exe update nonportable;gsudo.exe update globalapp --global') 'per-package gsudo dispatch'
Set-Item Function:Resolve-ElevationExecutable $originalResolver
Set-Item Function:Invoke-ElevatedScoop $originalElevated
Remove-Item Function:scoop

# Theme release and patch revision are compared independently; an old manifest has revision zero.
function New-ThemeManifest($Version, $Revision) {
    $m = @{ id='prettycation.glazelia'; type='config'; version=$Version }
    if ($null -ne $Revision) { $m.revision = $Revision }
    $m
}
Assert ((Get-ThemeUpdate (New-ThemeManifest 6 $null) (New-ThemeManifest 6 1)).available) 'same-version patch detected for legacy manifest'
Assert (!(Get-ThemeUpdate (New-ThemeManifest 6 1) (New-ThemeManifest 6 1)).available) 'same revision is current'
Assert ((Get-ThemeUpdate (New-ThemeManifest 6 9) (New-ThemeManifest 7 0)).available) 'new major theme version supersedes revision'
Assert (!(Get-ThemeUpdate (New-ThemeManifest 7 0) (New-ThemeManifest 6 9)).available) 'older release never downgrades newer version'
$foreign = New-ThemeManifest 100 1
$foreign.id = 'ashbornxs.yasbelestia'
$rejected = $false
try { Get-ThemeUpdate (New-ThemeManifest 6 0) $foreign | Out-Null } catch { $rejected = $true }
Assert $rejected 'foreign upstream manifest rejected'
# Reproduce a legacy Windows PowerShell parser failure with actual UTF-8 JSONC.
$utf8 = [System.Text.UTF8Encoding]::new($false)
$configDir = Join-Path $env:XDG_CONFIG_HOME 'scoop'
New-Item -ItemType Directory -Force $configDir | Out-Null
$rootJson = ConvertTo-Json -InputObject $env:SCOOP -Compress
$configPath = Join-Path $configDir 'config.json'
[IO.File]::WriteAllText($configPath, ('{ /* config */ "root_path": ' + $rootJson + ', }'), $utf8)
Assert ((Read-Json $configPath).root_path -eq $env:SCOOP) 'JSONC Scoop configuration with trailing comma'
$label = [string][char]0x6d4b + [char]0x8bd5
Add-Fixture 'jsonc' 'margin' $false $true
$jsoncInstalled = Join-Path $env:SCOOP 'apps/jsonc/current/manifest.json'
$jsoncLatest = Join-Path $env:SCOOP 'buckets/margin/bucket/a/jsonc.json'
$fixtureJson = @'
{
    // Windows PowerShell 5.1 rejects this comment.
    "version": "1",
    "url": "https://example.test/path//file",
    "description": "literal /* no comment */ and escaped \"quote\",}",
    "shortcuts": [["sample.exe", "__LABEL__",],],
    "admin": false,
}
'@
[IO.File]::WriteAllText($jsoncInstalled, $fixtureJson.Replace('__LABEL__', $label), $utf8)
[IO.File]::WriteAllText($jsoncLatest, '{ "version": "2", /* preserve elevation */ "admin": true, }', $utf8)
$data = Read-Json $jsoncInstalled
Assert ($data.url -eq 'https://example.test/path//file' -and $data.description -eq 'literal /* no comment */ and escaped "quote",}') 'JSONC normalization preserves quoted URL and script text'
Assert ($data.shortcuts[0][1] -eq $label) 'UTF-8 Chinese shortcut alias survives JSONC parsing'
$diagnostics = New-ScoopDiagnostics
$apps = @(Get-ScoopApps $diagnostics)
$entry = $apps | Where-Object id -eq 'jsonc'
Assert ($entry.known -and $entry.admin -and $entry.aliases -contains $label -and $diagnostics.errors.Count -eq 0) 'JSONC manifests retain Unicode ownership and administrator flags'

# A malformed bucket file must not abort other apps or discard ownership.
Add-Fixture 'brokenbucket' 'margin' $false $true
$brokenLatest = Join-Path $env:SCOOP 'buckets/margin/bucket/a/brokenbucket.json'
[IO.File]::WriteAllText($brokenLatest, '{"version":"2","admin": [true false]}', $utf8)
$diagnostics = New-ScoopDiagnostics
$apps = @(Get-ScoopApps $diagnostics)
$broken = $apps | Where-Object id -eq 'brokenbucket'
Assert ($broken -and !$broken.known -and $broken.aliases -contains 'brokenbucket') 'malformed latest manifest skipped but Scoop ownership retained'
Assert (($apps | Where-Object id -eq 'ordinary').known -and !$diagnostics.ownershipIncomplete) 'broken bucket manifest does not stop healthy packages or WinGet ownership'
Assert (($diagnostics.errors -join ';').Contains($brokenLatest)) 'diagnostics identify invalid bucket file without its contents'
$inventoryResult = & $script -Mode Inventory | ConvertFrom-Json
Assert ($inventoryResult.scoop.Count -eq 8 -and $inventoryResult.scoopErrors.Count -gt 0 -and !$inventoryResult.scoopOwnershipIncomplete) 'Inventory returns one valid JSON object and healthy packages despite corrupt JSON'

# An invalid current manifest must not fall back to stale elevation or unknown aliases.
Add-Fixture 'brokeninstalled' 'main' $false $false
$brokenCurrent = Join-Path $env:SCOOP 'apps/brokeninstalled/current/scoop-manifest.json'
[IO.File]::WriteAllText($brokenCurrent, '{"version":"1","shortcuts": [ "a" "b" ]}', $utf8)
$diagnostics = New-ScoopDiagnostics
$apps = @(Get-ScoopApps $diagnostics)
$broken = $apps | Where-Object id -eq 'brokeninstalled'
Assert ($broken -and !$broken.known -and $diagnostics.ownershipIncomplete) 'invalid modern installed manifest is not replaced by stale legacy metadata'
Assert (($apps | Where-Object id -eq 'ordinary').known) 'healthy Scoop updates survive corrupt installed metadata'
$inventory = @{scoop=$apps;tracked=$records;trackingError='';scoopOwnershipIncomplete=$diagnostics.ownershipIncomplete}
Assert (-not (Test-WingetOwner $inventory 'Vendor.WingetOnly' '2' 'WinGet Only')) 'WinGet fails closed when Scoop ownership cannot be verified'
# Identity and URL are checked against source; no destructive theme installation in CI.
$manifest = Get-Content (Join-Path $PSScriptRoot '../manifest.json') -Raw | ConvertFrom-Json
Assert ($manifest.id -eq 'prettycation.glazelia' -and $manifest.version -ge 5) 'fork identity and version'
$qml = Get-Content (Join-Path $PSScriptRoot '../widgets/FrameUtilities/FrameUtilities.qml') -Raw
Assert ($qml -match 'windowsUpdate: false' -and $qml -notmatch 'restartRequired|updates\.install\("windows"') 'Windows Update disabled'
Assert ($qml -match 'yasbc addons install https://github.com/prettycation/glazelia') 'fork-only update command'
