param(
    [ValidateSet('Inventory','Theme','Install','Terminal','Library')][string]$Mode = 'Inventory',
    [string]$Packages
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

function Read-Json($Path) {
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    # Scoop manifests and configuration are UTF-8, including on Windows PowerShell 5.1.
    $text = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    try { $data = ConvertFrom-Json -InputObject $text -ErrorAction Stop }
    catch {
        # Windows PowerShell's JSON parser rejects comments and trailing commas that
        # modern PowerShell accepts. Match complete quoted strings first, so URLs,
        # embedded scripts, escaped quotes and comma/brace characters are untouched.
        try {
            $text = [regex]::Replace($text, '"(?:\\.|[^"\\])*"|//[^\r\n]*|/\*[\s\S]*?\*/', [System.Text.RegularExpressions.MatchEvaluator]{
                param($match)
                if ($match.Value.StartsWith('"')) { $match.Value } else { ' ' }
            })
            $text = [regex]::Replace($text, '"(?:\\.|[^"\\])*"|(?<=[\w"\]}])\s*,(?=\s*[\]}])', [System.Text.RegularExpressions.MatchEvaluator]{
                param($match)
                if ($match.Value.StartsWith('"')) { $match.Value } else { '' }
            })
            $data = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        } catch { throw "Cannot parse JSON: $Path" }
    }
    if ($data -isnot [System.Management.Automation.PSCustomObject]) { throw "Expected JSON object: $Path" }
    $data
}
function Read-ScoopJson($Path, $Diagnostics, [switch]$Ownership) {
    try { Read-Json $Path }
    catch {
        $Diagnostics.errors.Add("Cannot read Scoop JSON: $Path")
        if ($Ownership) { $Diagnostics.ownershipIncomplete = $true }
    }
}
function Read-ScoopMetadata($Directory, $Preferred, $Legacy, $Diagnostics) {
    $path = Join-Path $Directory $Preferred
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { $path = Join-Path $Directory $Legacy }
    # Do not trust potentially stale legacy metadata when a modern file exists but is invalid.
    Read-ScoopJson $path $Diagnostics -Ownership
}
function New-ScoopDiagnostics {
    @{ errors = [System.Collections.Generic.List[string]]::new(); ownershipIncomplete = $false }
}
function Scoop-Roots($Diagnostics) {
    $configHome = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
    $config = Read-ScoopJson (Join-Path $configHome 'scoop/config.json') $Diagnostics -Ownership
    $shim = Get-Command scoop -ErrorAction SilentlyContinue | Select-Object -First 1
    $fromShim = if ($shim -and $shim.Source -and (Split-Path (Split-Path $shim.Source) -Leaf) -eq 'shims') {
        Split-Path (Split-Path $shim.Source)
    }
    $userRoot = @($env:SCOOP, $config.root_path, $fromShim, (Join-Path $HOME 'scoop')) |
        Where-Object { $_ } | Select-Object -First 1
    $globalRoot = @($env:SCOOP_GLOBAL, $config.global_path, (Join-Path $env:ProgramData 'scoop')) |
        Where-Object { $_ } | Select-Object -First 1
    @(@{root=$userRoot; global=$false}, @{root=$globalRoot; global=$true})
}
function Get-ScoopApps($Diagnostics = (New-ScoopDiagnostics)) {
    $roots = @(Scoop-Roots $Diagnostics)
    $bucketIndexes = @{}
    # An ARP entry whose executable/installer lives under Scoop belongs to that app even if its display name differs.
    $uninstall = @(Get-ItemProperty -Path @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    ) -ErrorAction SilentlyContinue)
    foreach ($scope in $roots) {
        $appsPath = Join-Path $scope.root 'apps'
        if (!(Test-Path -LiteralPath $appsPath)) { continue }
        foreach ($app in Get-ChildItem -LiteralPath $appsPath -Directory) {
            $current = Join-Path $app.FullName 'current'
            if (!(Test-Path -LiteralPath $current) -and (Get-Command scoop -ErrorAction SilentlyContinue)) {
                # Scoop's no_junction configuration uses the actual version directory.
                $prefix = & scoop prefix $app.Name 2>$null | Select-Object -Last 1
                if ($prefix -and ([string]$prefix).StartsWith($app.FullName + '\', [StringComparison]::OrdinalIgnoreCase)) {
                    $current = [string]$prefix
                }
            }
            if ($app.Name -eq 'scoop' -or !(Test-Path -LiteralPath $current -PathType Container)) { continue }
            # Retain app identity even if its metadata cannot be read. Never update
            # an app whose installed manifest or latest bucket manifest is unresolved.
            $installed = Read-ScoopMetadata $current 'scoop-install.json' 'install.json' $Diagnostics
            $manifest = Read-ScoopMetadata $current 'scoop-manifest.json' 'manifest.json' $Diagnostics
            $metadataKnown = [bool]($installed -and $manifest -and $manifest.version)
            if (!$metadataKnown) {
                $Diagnostics.ownershipIncomplete = $true
                $Diagnostics.errors.Add("Incomplete Scoop metadata: $current")
            }
            $bucket = [string]$installed.bucket
            $latest = $null
            if ($bucket -match '^[\w.-]+$') {
                $bucketPath = Join-Path $roots[0].root "buckets/$bucket"
                if (Test-Path -LiteralPath $bucketPath) {
                    if (!$bucketIndexes.ContainsKey($bucket)) {
                        $index = @{}
                        $manifestDir = Join-Path $bucketPath 'bucket'
                        if (!(Test-Path -LiteralPath $manifestDir)) { $manifestDir = $bucketPath }
                        foreach ($file in Get-ChildItem -LiteralPath $manifestDir -Recurse -File -Filter '*.json' |
                            Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' }) {
                            $index[$file.BaseName] = @($index[$file.BaseName]) + @($file.FullName) | Where-Object { $_ }
                        }
                        $bucketIndexes[$bucket] = $index
                    }
                    $candidates = @($bucketIndexes[$bucket][$app.Name] | Where-Object { $_ })
                    if ($candidates.Count -eq 1) { $latest = Read-ScoopJson $candidates[0] $Diagnostics }
                }
            }
            $aliases = @($app.Name, $manifest.name, $app.Name.Split('.')[-1])
            foreach ($shortcut in $manifest.shortcuts) {
                if ($shortcut -is [array] -and $shortcut.Count -ge 2) { $aliases += [string]$shortcut[1] }
            }
            # Include architecture-specific shortcut names and any explicit WinGet package identity.
            foreach ($arch in $manifest.architecture.PSObject.Properties) {
                foreach ($shortcut in $arch.Value.shortcuts) {
                    if ($shortcut -is [array] -and $shortcut.Count -ge 2) { $aliases += [string]$shortcut[1] }
                }
            }
            $aliases += @($manifest.winget, $manifest.winget_id)
            $appPath = $app.FullName.TrimEnd('\') + '\'
            foreach ($entry in $uninstall) {
                $paths = @($entry.InstallLocation, $entry.DisplayIcon, $entry.UninstallString, $entry.QuietUninstallString)
                if ($paths | Where-Object { $_ -and ([Environment]::ExpandEnvironmentVariables([string]$_)).IndexOf($appPath, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) {
                    $aliases += @($entry.DisplayName, $entry.WinGetPackageIdentifier)
                }
            }
            [pscustomobject]@{
                id = $app.Name; bucket = $bucket; global = $scope.global
                admin = [bool]($scope.global -or $bucket -eq 'noportable' -or $manifest.admin -eq $true -or $latest.admin -eq $true)
                known = [bool]($metadataKnown -and $latest -and $latest.version); held = [bool]($installed.hold -eq $true); aliases = @($aliases | Where-Object { $_ -is [string] -and $_ } | Select-Object -Unique)
            }
        }
    }
}

# WinGet's private tracking index records installer operations, unlike winget list's ARP correlation.
# Read it without modifying it or requiring an extra SQLite executable/module.
function Get-WingetTracked {
    $state = Join-Path $env:LOCALAPPDATA 'Packages/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe/LocalState'
    if (!('YasbelestiaTracking' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class YasbelestiaTracking {
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_open_v2(byte[] path, out IntPtr db, int flags, IntPtr vfs);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_busy_timeout(IntPtr db, int ms);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr stmt, IntPtr tail);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr stmt);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text(IntPtr stmt, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_bytes(IntPtr stmt, int column);
    [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr stmt);
    static byte[] Utf8(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }
    static string Read(IntPtr stmt, int column) {
        IntPtr p = sqlite3_column_text(stmt, column);
        byte[] bytes = new byte[sqlite3_column_bytes(stmt, column)];
        if (p != IntPtr.Zero) Marshal.Copy(p, bytes, 0, bytes.Length);
        return Encoding.UTF8.GetString(bytes);
    }
    public static string[] Records(string path) {
        IntPtr db = IntPtr.Zero, stmt = IntPtr.Zero;
        var result = new List<string>();
        try {
            if (sqlite3_open_v2(Utf8(path), out db, 1, IntPtr.Zero) != 0) throw new Exception("Cannot open tracking catalog");
            sqlite3_busy_timeout(db, 2000);
            if (sqlite3_prepare_v2(db, Utf8("SELECT ids.id, versions.version FROM manifest JOIN ids ON manifest.id=ids.rowid JOIN versions ON manifest.version=versions.rowid"), -1, out stmt, IntPtr.Zero) != 0)
                throw new Exception("Unsupported WinGet tracking schema");
            int status;
            while ((status = sqlite3_step(stmt)) == 100) result.Add(Read(stmt, 0) + "\t" + Read(stmt, 1));
            if (status != 101) throw new Exception("Cannot read tracking catalog");
            return result.ToArray();
        } finally {
            if (stmt != IntPtr.Zero) sqlite3_finalize(stmt);
            if (db != IntPtr.Zero) sqlite3_close(db);
        }
    }
}
'@
    }
    if (!(Test-Path -LiteralPath $state)) { return }
    foreach ($folder in Get-ChildItem -LiteralPath $state -Directory) {
        $db = Join-Path $folder.FullName 'installed.db'
        if (!(Test-Path -LiteralPath $db -PathType Leaf)) { continue }
        foreach ($record in [YasbelestiaTracking]::Records($db)) {
            $id, $version = $record -split "`t", 2
            [pscustomobject]@{ id = $id; version = $version }
        }
    }
}
function Get-Inventory {
    $diagnostics = New-ScoopDiagnostics
    $scoop = @(Get-ScoopApps $diagnostics)
    $tracked = @()
    $trackingError = ''
    try { $tracked = @(Get-WingetTracked) } catch { $trackingError = $_.Exception.Message }
    @{ scoop = $scoop; tracked = $tracked; trackingError = $trackingError; scoopErrors = @($diagnostics.errors.ToArray()); scoopOwnershipIncomplete = $diagnostics.ownershipIncomplete }
}

function Normalize-Name([string]$Name) {
    ($Name.ToLowerInvariant() -replace '[^a-z0-9\u0080-\uffff]', '')
}

function Test-WingetOwner($Inventory, [string]$Id, [string]$Version, [string]$Name) {
    if ($Inventory.trackingError -or $Inventory.scoopOwnershipIncomplete) { return $false }
    if (!($Inventory.tracked | Where-Object { $_.id -eq $Id -and $_.version -eq $Version })) { return $false }
    $names = @($Id, $Id.Split('.')[-1], $Name) | ForEach-Object { Normalize-Name $_ }
    foreach ($app in $Inventory.scoop) {
        foreach ($alias in $app.aliases) {
            $key = Normalize-Name $alias
            if ($key -and $key -in $names) { return $false }
        }
    }
    return $true
}

function Resolve-ElevationExecutable {
    # Resolve only actual executables. Scoop may expose an extensionless sudo shim
    # which Windows tries to open as a document rather than execute.
    $gsudo = Get-Command gsudo.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($gsudo) { return $gsudo.Source }
    # The bar may have inherited PATH before gsudo was installed.
    foreach ($scope in @(Scoop-Roots (New-ScoopDiagnostics))) {
        $candidate = Join-Path $scope.root 'shims/gsudo.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    $sudo = Get-Command sudo.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($sudo) { return $sudo.Source }
}

function Invoke-ElevatedScoop($Executable, [string[]]$Arguments) {
    # Scoop itself is normally a PowerShell shim. Explicitly start PowerShell
    # through the elevation executable rather than ask Windows to open a shim.
    $quoted = @($Arguments | ForEach-Object { "'" + $_.Replace("'", "''") + "'" })
    $command = '& scoop ' + ($quoted -join ' ') + '; exit $LASTEXITCODE'
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $shell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    & $Executable $shell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded
}

function Invoke-ScoopUpdate($App) {
    $arguments = @('update', $App.id)
    if ($App.global) { $arguments += '--global' }
    if ($App.admin) {
        $elevation = Resolve-ElevationExecutable
        if (!$elevation) {
            Write-Warning 'Neither gsudo.exe nor sudo.exe was found; administrator update skipped.'
            $global:LASTEXITCODE = 1
            return
        }
        Invoke-ElevatedScoop $elevation $arguments
    } else { & scoop @arguments }
}

function Get-ThemeRevision($Manifest) {
    if ($null -eq $Manifest.revision) { return 0 }
    if (($Manifest.revision -isnot [int] -and $Manifest.revision -isnot [long]) -or $Manifest.revision -lt 0) {
        throw 'Invalid theme revision'
    }
    return $Manifest.revision
}

function Get-ThemeUpdate($Local, $Remote) {
    if (!$Local -or $Local.id -ne 'prettycation.glazelia' -or $Local.type -ne 'config' -or
        !$Remote -or $Remote.id -ne 'prettycation.glazelia' -or $Remote.type -ne 'config' -or
        ($Local.version -isnot [int] -and $Local.version -isnot [long]) -or
        ($Remote.version -isnot [int] -and $Remote.version -isnot [long])) {
        throw 'Invalid Glazelia manifest'
    }
    $localRevision = Get-ThemeRevision $Local
    $remoteRevision = Get-ThemeRevision $Remote
    @{
        available = ($Remote.version -gt $Local.version -or
            ($Remote.version -eq $Local.version -and $remoteRevision -gt $localRevision))
        version = $Remote.version
        revision = $remoteRevision
        localVersion = $Local.version
        localRevision = $localRevision
    }
}

switch ($Mode) {
    'Inventory' { Get-Inventory | ConvertTo-Json -Depth 8 -Compress }
    'Theme' {
        $local = Read-Json (Join-Path $PSScriptRoot '../../manifest.json')
        $remote = Invoke-RestMethod 'https://raw.githubusercontent.com/prettycation/glazelia/HEAD/manifest.json' -TimeoutSec 30
        if ($remote -is [string]) { $remote = ConvertFrom-Json -InputObject $remote -ErrorAction Stop }
        Get-ThemeUpdate $local $remote | ConvertTo-Json -Compress
    }
    'Install' {
        # Only validated ids, versions and names from the UI are passed as a base64 JSON argument.
        if ($Packages -notmatch '^[A-Za-z0-9+/=]+$') { throw 'Invalid package selection' }
        $arg = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Mode Terminal -Packages $Packages"
        $p = Start-Process powershell.exe -ArgumentList $arg -Wait -PassThru
        exit $p.ExitCode
    }
    'Terminal' {
        $exitCode = 0
        try {
            $selection = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Packages)) | ConvertFrom-Json
            if (!$selection) { throw 'No packages selected for update.' }
            $inventory = Get-Inventory
            foreach ($package in @($selection)) {
                if ($package.id -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*$') { throw 'Invalid package id' }
                Write-Host ">> Updating $($package.id)" -ForegroundColor Cyan
                $global:LASTEXITCODE = 0
                if ($package.source -eq 'scoop') {
                    $matches = @($inventory.scoop | Where-Object id -eq $package.id)
                    if ($matches.Count -ne 1 -or !$matches[0].known) {
                        Write-Host 'Cannot unambiguously resolve the current bucket manifest; update skipped.' -ForegroundColor Red
                        $exitCode = 1
                        continue
                    }
                    $app = $matches[0]
                    if ($app.held) {
                        Write-Host 'Scoop app is held; update skipped.' -ForegroundColor Red
                        $exitCode = 1
                        continue
                    }
                    Invoke-ScoopUpdate $app
                } elseif ($package.source -eq 'winget' -and (Test-WingetOwner $inventory $package.id $package.installedVersion $package.name)) {
                    & winget upgrade --id $package.id --exact --accept-source-agreements --accept-package-agreements --disable-interactivity
                } else {
                    Write-Host 'No confirmed package ownership; update skipped.' -ForegroundColor Red
                    $exitCode = 1
                    continue
                }
                if ($LASTEXITCODE -ne 0) {
                    Write-Host "$($package.source) returned exit code $LASTEXITCODE for $($package.id)." -ForegroundColor Red
                    $exitCode = 1
                }
            }
        } catch {
            $exitCode = 1
            Write-Host ($_ | Out-String).Trim() -ForegroundColor Red
        }
        Read-Host 'Press Enter to close' | Out-Null
        exit $exitCode
    }
}
