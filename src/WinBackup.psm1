#Requires -Version 5.1
# Each config item goes to <Destination>\<ItemName>\. manifest.json keeps the original paths
# as %USERPROFILE%\... so restore also works on a new install with another user name.

Set-StrictMode -Version 2.0

$script:WbVersion = '0.2.0'
$script:WbLogFile = $null
$script:ScriptExtensions = '\.(ps1|psm1|bat|cmd|vbs|js|ahk|py|pyw)$'

# ---- logging

function Write-WbLog {
    param(
        [Parameter(Position = 0)][AllowEmptyString()][string]$Message,
        [Parameter(Position = 1)][ValidateSet('Info', 'Head', 'Ok', 'Warn', 'Error', 'Dim')][string]$Level = 'Info'
    )
    $colors = @{ Info = 'Gray'; Head = 'Yellow'; Ok = 'Green'; Warn = 'Magenta'; Error = 'Red'; Dim = 'DarkGray' }
    Write-Host $Message -ForegroundColor $colors[$Level]
    if ($script:WbLogFile) { Add-Content -LiteralPath $script:WbLogFile -Value $Message -Encoding UTF8 }
}

function Format-WbSize([long]$Bytes) {
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return "$Bytes B"
}

# ---- paths and %ENV% tokens

function Expand-WbPath([string]$Path) {
    [Environment]::ExpandEnvironmentVariables($Path)
}

function Get-WbEnvTokens {
    $names = 'LOCALAPPDATA', 'APPDATA', 'USERPROFILE', 'ProgramData', 'ProgramFiles(x86)', 'ProgramFiles', 'SystemRoot', 'SystemDrive'
    $tokens = foreach ($n in $names) {
        $v = [Environment]::GetEnvironmentVariable($n)
        if ($v) { [pscustomobject]@{ Token = "%$n%"; Value = $v.TrimEnd('\') } }
    }
    # longest value first, so %LOCALAPPDATA% wins over %USERPROFILE%
    @($tokens | Sort-Object { $_.Value.Length } -Descending)
}

function ConvertTo-WbTokenPath([string]$Path) {
    foreach ($t in Get-WbEnvTokens) {
        if ($Path -ieq $t.Value -or $Path.StartsWith($t.Value + '\', [StringComparison]::OrdinalIgnoreCase)) {
            return $t.Token + $Path.Substring($t.Value.Length)
        }
    }
    $Path
}

# C:\Users\me\Documents -> ~\Documents, for display only
function Format-WbHomePath([string]$Path) {
    $h = $env:USERPROFILE.TrimEnd('\')
    if ($Path -ieq $h) { return '~' }
    if ($Path.StartsWith($h + '\', [StringComparison]::OrdinalIgnoreCase)) { return '~' + $Path.Substring($h.Length) }
    $Path
}

# D:\Backups\, d:/backups -> D:\Backups
function ConvertTo-WbCleanPath([string]$Path) {
    $p = [IO.Path]::GetFullPath((Expand-WbPath $Path.Trim().Trim('"')))
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    if ($p -match '^[a-z]:') { $p = $p.Substring(0, 1).ToUpper() + $p.Substring(1) }
    $p
}

function Test-WbNameMatch([string]$Name, [string[]]$Patterns) {
    if (-not $Patterns) { return $false }
    foreach ($p in $Patterns) { if ($Name -like $p) { return $true } }
    $false
}

function Test-WbPrefix([string]$Path, [string[]]$Prefixes) {
    if (-not $Prefixes) { return $false }
    foreach ($p in $Prefixes) { if ($Path.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    $false
}

function Get-WbDirPrefix([string]$Path) {
    [IO.Path]::GetFullPath((Expand-WbPath $Path)).TrimEnd('\') + '\'
}

# Walks a folder tree without following junctions. Stops early once StopAfterBytes is exceeded,
# so "is this folder small?" never has to enumerate a huge tree.
function Get-WbFileList {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$SkipDirNames,
        [string[]]$SkipFilePatterns,
        [string[]]$SkipPrefixes,
        [long]$StopAfterBytes = 0
    )
    $files = New-Object 'System.Collections.Generic.List[IO.FileInfo]'
    $total = [long]0
    $truncated = $false
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    $stack.Push($Root)
    while ($stack.Count -gt 0 -and -not $truncated) {
        $dir = $stack.Pop()
        foreach ($c in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            if ($c.PSIsContainer) {
                if ($c.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if (Test-WbNameMatch $c.Name $SkipDirNames) { continue }
                if (Test-WbPrefix ($c.FullName.TrimEnd('\') + '\') $SkipPrefixes) { continue }
                $stack.Push($c.FullName)
            } else {
                if (Test-WbNameMatch $c.Name $SkipFilePatterns) { continue }
                $files.Add($c)
                $total += $c.Length
                if ($StopAfterBytes -gt 0 -and $total -gt $StopAfterBytes) { $truncated = $true; break }
            }
        }
    }
    [pscustomobject]@{ Files = $files; TotalBytes = $total; Truncated = $truncated }
}

# ---- config

function Initialize-WbConfig {
    param([Parameter(Mandatory)][hashtable]$Config, [string]$Origin = 'config')
    $defaults = @{
        Backup_old         = @()
        Backup_old_exclude = @()
        SmallDirLimitMB    = 50
        GitRoots        = @()
        Autostart       = $true
        AppList         = $true
        PostgreSQL      = @{ Enabled = $false }
        Items           = @()
        Registry        = @()
    }
    foreach ($k in $defaults.Keys) { if (-not $Config.ContainsKey($k)) { $Config[$k] = $defaults[$k] } }
    if (-not $Config.ContainsKey('Destination') -or -not $Config.Destination) { throw "$Origin has no Destination." }
    $Config.Destination = [IO.Path]::GetFullPath((Expand-WbPath $Config.Destination)).TrimEnd('\')
    $Config.Items = @($Config.Items)
    $Config.Registry = @($Config.Registry)

    $seen = @{}
    foreach ($it in $Config.Items) {
        if ($it -isnot [hashtable] -or -not $it.Name -or -not $it.Path) { throw "$Origin`: every item needs Name and Path." }
        if ($it.Name -match '[\\/:*?"<>|]' -or $it.Name.StartsWith('_')) { throw "$Origin`: item name '$($it.Name)' must be a plain folder name not starting with '_'." }
        if ($seen.ContainsKey($it.Name)) { throw "$Origin`: duplicate item name '$($it.Name)'." }
        $seen[$it.Name] = $true
    }
    foreach ($r in $Config.Registry) {
        if ($r -isnot [hashtable] -or -not $r.Name -or -not $r.Key) { throw "$Origin`: every Registry entry needs Name and Key." }
    }
    $Config
}

function Import-WbConfig {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "Config not found: $Path. Create one with: winbackup init" }
    $cfg = Import-PowerShellDataFile -LiteralPath $Path
    Initialize-WbConfig -Config $cfg -Origin $Path
}

# Turns config items into concrete entries: wildcards expanded, 'Only' children listed.
function Resolve-WbEntries {
    param([Parameter(Mandatory)][hashtable]$Config, [string[]]$Only)
    foreach ($it in $Config.Items) {
        if ($Only -and -not (Test-WbNameMatch $it.Name $Only)) { continue }
        if ($it.ContainsKey('Enabled') -and -not $it['Enabled']) { continue }
        $exclude = @($it['Exclude'] | Where-Object { $_ })
        $excludeFiles = @($it['ExcludeFiles'] | Where-Object { $_ })
        $expanded = Expand-WbPath $it.Path
        $wild = [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($expanded)
        $found = @()
        if ($wild) { $found = @(Get-Item -Path $expanded -Force -ErrorAction SilentlyContinue) }
        elseif (Test-Path -LiteralPath $expanded) { $found = @(Get-Item -LiteralPath $expanded -Force) }

        if ($found.Count -eq 0) {
            [pscustomobject]@{ Item = $it.Name; Kind = 'missing'; Source = $expanded; Stored = $it.Name; Exclude = $exclude; ExcludeFiles = $excludeFiles }
            continue
        }
        foreach ($f in $found) {
            if (-not $f.PSIsContainer) {
                [pscustomobject]@{ Item = $it.Name; Kind = 'file'; Source = $f.FullName; Stored = (Join-Path $it.Name $f.Name); Exclude = $exclude; ExcludeFiles = $excludeFiles }
                continue
            }
            $base = if ($wild) { Join-Path $it.Name $f.Name } else { $it.Name }
            if ($it['Only']) {
                foreach ($o in @($it['Only'])) {
                    $p = Join-Path $f.FullName $o
                    if (-not (Test-Path -LiteralPath $p)) { continue }
                    $kind = if ((Get-Item -LiteralPath $p -Force).PSIsContainer) { 'dir' } else { 'file' }
                    [pscustomobject]@{ Item = $it.Name; Kind = $kind; Source = $p; Stored = (Join-Path $base $o); Exclude = $exclude; ExcludeFiles = $excludeFiles }
                }
            } else {
                [pscustomobject]@{ Item = $it.Name; Kind = 'dir'; Source = $f.FullName; Stored = $base; Exclude = $exclude; ExcludeFiles = $excludeFiles }
            }
        }
    }
}

# ---- duplicate detection against older backups

# A file is "already saved" only when an older backup holds a file with the same NAME and the
# same CONTENT. Empty files never match (they all share one hash).
function Get-WbDupKey([IO.FileInfo]$File) {
    if ($File.Length -le 0) { return $null }
    $h = Get-FileHash -LiteralPath $File.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue
    if ($h) { return '{0}|{1}' -f $File.Name.ToLowerInvariant(), $h.Hash }
    $null
}

function New-WbDupIndex {
    param([string[]]$Roots, [string[]]$Exclude, [long]$MaxFileBytes)
    $index = @{}
    $skip = @($Exclude | Where-Object { $_ } | ForEach-Object { Get-WbDirPrefix $_ })
    foreach ($root in @($Roots | Where-Object { $_ })) {
        $r = Expand-WbPath $root
        if (-not (Test-Path -LiteralPath $r)) { continue }
        foreach ($f in (Get-WbFileList -Root $r -SkipPrefixes $skip).Files) {
            if ($f.Length -le 0 -or $f.Length -gt $MaxFileBytes) { continue }
            $k = Get-WbDupKey $f
            if ($k -and -not $index.ContainsKey($k)) { $index[$k] = $f.FullName }
        }
    }
    $index
}

# ---- copy primitives

function Copy-WbFile([string]$Source, [string]$Target) {
    $s = Get-Item -LiteralPath $Source -Force
    $d = Get-Item -LiteralPath $Target -Force -ErrorAction SilentlyContinue
    if ($d -and $d.Length -eq $s.Length -and $d.LastWriteTimeUtc -eq $s.LastWriteTimeUtc) { return 'same' }
    [void][IO.Directory]::CreateDirectory((Split-Path $Target -Parent))
    if ($d) { [IO.File]::SetAttributes($Target, [IO.FileAttributes]::Normal) }
    [IO.File]::Copy($Source, $Target, $true)
    'copied'
}

function Invoke-WbRobocopy {
    param(
        [string]$Source, [string]$Target,
        [string[]]$ExcludeDirs, [string[]]$ExcludeFiles,
        [string]$LogFile, [switch]$ListOnly, [switch]$SkipNewerAtTarget
    )
    $rcArgs = @($Source, $Target, '/E', '/R:1', '/W:1', '/XJ', '/NP', '/NJH', '/NJS', '/NDL', '/MT:8')
    if ($ListOnly) { $rcArgs += @('/L', '/NC', '/NS', '/FP') } else { $rcArgs += '/NFL' }
    if ($SkipNewerAtTarget) { $rcArgs += '/XO' }
    if ($LogFile -and -not $ListOnly) { $rcArgs += "/LOG+:$LogFile" }
    if ($ExcludeDirs) { $rcArgs += '/XD'; $rcArgs += $ExcludeDirs }
    if ($ExcludeFiles) { $rcArgs += '/XF'; $rcArgs += $ExcludeFiles }
    $out = & robocopy.exe @rcArgs
    [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = @($out) }
}

# ---- backing up one entry

function Invoke-WbEntry {
    param([Parameter(Mandatory)]$Entry, [Parameter(Mandatory)][hashtable]$Ctx)
    $target = Join-Path $Ctx.Destination $Entry.Stored
    $record = [ordered]@{
        item   = $Entry.Item
        kind   = $Entry.Kind
        source = ConvertTo-WbTokenPath $Entry.Source
        stored = $Entry.Stored
        dedup  = @()
        status = ''
    }

    if ($Entry.Kind -eq 'missing') {
        Write-WbLog "  skip (not found): $($Entry.Source)" Dim
        $record.status = 'missing'
        return $record
    }

    if ($Entry.Kind -eq 'file') {
        $f = Get-Item -LiteralPath $Entry.Source -Force
        $k = if ($Ctx.DupIndex.Count) { Get-WbDupKey $f } else { $null }
        if ($k -and $Ctx.DupIndex.ContainsKey($k)) {
            Write-WbLog "file: $($Entry.Source)  (already in $($Ctx.DupIndex[$k]))" Dim
            $record.dedup = @(@{ file = $record.source; copy = $Ctx.DupIndex[$k] })
            $record.stored = $null
            $record.status = 'dedup'
            $Ctx.Stats.DedupFiles++
            return $record
        }
        Write-WbLog "file: $($Entry.Source)"
        try {
            [void](Copy-WbFile $Entry.Source $target)
            $record.status = 'ok'
        } catch {
            Write-WbLog "  ERROR: $($_.Exception.Message)" Error
            $Ctx.Failed.Add($Entry.Source)
            $record.status = 'failed'
        }
        return $record
    }

    # directory
    $scan = Get-WbFileList -Root $Entry.Source -SkipDirNames $Entry.Exclude -SkipFilePatterns $Entry.ExcludeFiles `
        -SkipPrefixes $Ctx.SkipPrefixes -StopAfterBytes $Ctx.SmallLimit
    if (-not $scan.Truncated) {
        $files = $scan.Files
        $nonEmpty = @($files | Where-Object { $_.Length -gt 0 })
        if ($Ctx.DupIndex.Count -and $nonEmpty.Count) {
            $dups = @(foreach ($f in $nonEmpty) {
                    $k = Get-WbDupKey $f
                    if ($k -and $Ctx.DupIndex.ContainsKey($k)) { @{ file = (ConvertTo-WbTokenPath $f.FullName); copy = $Ctx.DupIndex[$k] } }
                })
            if ($dups.Count -eq $nonEmpty.Count) {
                # every file is already in an older backup: skip the folder as a whole.
                # Empty files (lock files and such) carry no data: remember them so restore recreates them.
                Write-WbLog "dir : $($Entry.Source)  (all $($files.Count) files already in older backups)" Dim
                $empties = @($files | Where-Object { $_.Length -eq 0 } | ForEach-Object { @{ file = (ConvertTo-WbTokenPath $_.FullName); copy = '' } })
                $record.dedup = $dups + $empties
                $record.stored = $null
                $record.status = 'dedup'
                $Ctx.Stats.DedupFiles += $files.Count
                return $record
            }
        }
        Write-WbLog "dir : $($Entry.Source)"
        $rootFull = (Get-Item -LiteralPath $Entry.Source -Force).FullName.TrimEnd('\')
        $failedHere = 0
        foreach ($f in $files) {
            try { [void](Copy-WbFile $f.FullName (Join-Path $target $f.FullName.Substring($rootFull.Length + 1))) }
            catch { $failedHere++; Write-WbLog "  ERROR: $($f.FullName): $($_.Exception.Message)" Error }
        }
        if ($failedHere) { $Ctx.Failed.Add($Entry.Source); $record.status = 'failed' } else { $record.status = 'ok' }
        return $record
    }

    Write-WbLog "dir : $($Entry.Source)  (large, robocopy)"
    $xd = @($Entry.Exclude) + @($Ctx.SkipPrefixes | ForEach-Object { $_.TrimEnd('\') }) | Where-Object { $_ }
    $rc = Invoke-WbRobocopy -Source $Entry.Source -Target $target -ExcludeDirs $xd -ExcludeFiles $Entry.ExcludeFiles -LogFile $Ctx.RobocopyLog
    if ($rc.ExitCode -ge 8) {
        Write-WbLog "  ERROR: robocopy exit code $($rc.ExitCode), see _meta\robocopy.log" Error
        $Ctx.Failed.Add($Entry.Source)
        $record.status = 'failed'
    } else { $record.status = 'ok' }
    $record
}

# ---- extras: git, autostart, registry, scheduled tasks, app list, PostgreSQL

function Get-WbGitReport {
    param([string[]]$Roots)
    if (-not $Roots -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return }
    foreach ($root in $Roots) {
        $r = Expand-WbPath $root
        if (-not (Test-Path -LiteralPath $r)) { continue }
        Get-ChildItem -LiteralPath $r -Recurse -Force -Directory -Filter .git -Depth 4 -ErrorAction SilentlyContinue | ForEach-Object {
            $repo = $_.Parent.FullName
            $dirty = @(git -C $repo status --porcelain 2>$null).Count
            $ahead = @(git -C $repo log --oneline '@{u}..' 2>$null).Count
            if ($dirty -or $ahead) { [pscustomobject]@{ Repo = $repo; Uncommitted = $dirty; Unpushed = $ahead } }
        }
    }
}

function Get-WbStartupFolders {
    @(
        [pscustomobject]@{ Name = 'Startup-User'; Path = (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup') },
        [pscustomobject]@{ Name = 'Startup-AllUsers'; Path = (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\StartUp') }
    )
}

# Scripts the user launches at logon (startup shortcuts, Run keys, scheduled tasks), wherever they live.
function Get-WbAutostartScripts {
    $lines = New-Object System.Collections.Generic.List[string]
    $shell = New-Object -ComObject WScript.Shell
    foreach ($sf in Get-WbStartupFolders) {
        Get-ChildItem -LiteralPath $sf.Path -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object {
            $sc = $shell.CreateShortcut($_.FullName)
            $lines.Add("$($sc.TargetPath) $($sc.Arguments)")
        }
    }
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run') {
        $props = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
        if ($props) { $props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { $lines.Add([string]$_.Value) } }
    }
    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notmatch '^\\Microsoft\\' } | ForEach-Object {
        foreach ($a in @($_.Actions)) {
            if ($a.PSObject.Properties['Execute']) { $lines.Add("$($a.Execute) $($a.Arguments)") }
        }
    }
    $found = foreach ($line in $lines) {
        foreach ($m in [regex]::Matches($line, '"([^"]+)"|(\S+)')) {
            $t = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
            $t = [Environment]::ExpandEnvironmentVariables($t)
            if ($t -match $script:ScriptExtensions -and (Test-Path -LiteralPath $t -PathType Leaf)) { (Get-Item -LiteralPath $t -Force).FullName }
        }
    }
    @($found | Sort-Object -Unique)
}

function ConvertTo-WbFlatName([string]$Path) {
    ((ConvertTo-WbTokenPath $Path) -replace '%', '' -replace '[\\/:*?"<>|]', '_').Trim('_')
}

function Export-WbRegistryKey([string]$Key, [string]$OutFile) {
    [void][IO.Directory]::CreateDirectory((Split-Path $OutFile -Parent))
    & reg.exe export $Key $OutFile /y 2>$null | Out-Null
    $LASTEXITCODE -eq 0
}

function Export-WbScheduledTasks([string]$Folder) {
    [void][IO.Directory]::CreateDirectory($Folder)
    $n = 0
    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notmatch '^\\Microsoft\\' } | ForEach-Object {
        $safe = (($_.TaskPath + $_.TaskName) -replace '[\\/:*?"<>|{} ]', '_').Trim('_')
        try {
            Export-ScheduledTask -TaskName $_.TaskName -TaskPath $_.TaskPath -ErrorAction Stop |
                Set-Content -LiteralPath (Join-Path $Folder "$safe.xml") -Encoding Unicode
            $n++
        } catch { Write-WbLog "  could not export task $($_.TaskName)" Warn }
    }
    $n
}

function Export-WbAppList([string]$Folder) {
    [void][IO.Directory]::CreateDirectory($Folder)
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -and -not ($_.PSObject.Properties['SystemComponent'] -and $_.SystemComponent) } |
        Sort-Object DisplayName -Unique |
        Select-Object DisplayName, DisplayVersion, Publisher, InstallLocation |
        Export-Csv -LiteralPath (Join-Path $Folder 'installed_apps.csv') -NoTypeInformation -Encoding UTF8
    Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { -not $_.IsFramework -and $_.SignatureKind -eq 'Store' } |
        Select-Object Name, Version |
        Export-Csv -LiteralPath (Join-Path $Folder 'store_apps.csv') -NoTypeInformation -Encoding UTF8
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        & winget export -o (Join-Path $Folder 'winget.json') --accept-source-agreements 2>$null | Out-Null
    }
}

function Invoke-WbPgDump {
    param([hashtable]$Pg, [string]$OutFile, [switch]$NoPrompt)
    $exe = Get-ChildItem "$env:ProgramFiles\PostgreSQL\*\bin\pg_dumpall.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $exe) { Write-WbLog '  pg_dumpall.exe not found, skipped' Dim; return $true }
    if ($NoPrompt -or -not [Environment]::UserInteractive) { Write-WbLog '  skipped (needs a password prompt; run without -NoPrompt)' Dim; return $true }
    $user = if ($Pg['User']) { $Pg['User'] } else { 'postgres' }
    $dbHost = if ($Pg['Host']) { $Pg['Host'] } else { 'localhost' }
    $sec = Read-Host "Password for PostgreSQL user '$user' (Enter to skip)" -AsSecureString
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
    if (-not $plain) { Write-WbLog '  skipped by user' Dim; return $true }
    $env:PGPASSWORD = $plain
    try {
        [void][IO.Directory]::CreateDirectory((Split-Path $OutFile -Parent))
        & $exe.FullName -U $user -h $dbHost -f $OutFile
        if ($LASTEXITCODE -eq 0) { Write-WbLog "  dump: $OutFile" Ok; return $true }
        Write-WbLog '  ERROR: pg_dumpall failed' Error
        return $false
    } finally { Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue }
}

# ---- commands

function Get-WbAutostartEntries {
    param([hashtable]$Config, [object[]]$Entries)
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($sf in Get-WbStartupFolders) {
        if (Test-Path -LiteralPath $sf.Path) {
            $out.Add([pscustomobject]@{ Item = '_autostart'; Kind = 'dir'; Source = $sf.Path; Stored = "_autostart\$($sf.Name)"; Exclude = @(); ExcludeFiles = @('desktop.ini') })
        }
    }
    $covered = @($Entries | Where-Object { $_.Kind -eq 'dir' } | ForEach-Object { $_.Source.TrimEnd('\') + '\' })
    foreach ($s in Get-WbAutostartScripts) {
        if (Test-WbPrefix $s $covered) { continue }
        $dir = Split-Path $s -Parent
        $siblings = @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue).Count
        if ($siblings -le 20 -and -not (Test-WbPrefix ($dir + '\') $covered)) {
            $out.Add([pscustomobject]@{ Item = '_autostart'; Kind = 'dir'; Source = $dir; Stored = "_autostart\scripts\$(ConvertTo-WbFlatName $dir)"; Exclude = @(); ExcludeFiles = @() })
        } else {
            $out.Add([pscustomobject]@{ Item = '_autostart'; Kind = 'file'; Source = $s; Stored = "_autostart\scripts\$(ConvertTo-WbFlatName $s)"; Exclude = @(); ExcludeFiles = @() })
        }
    }
    # one folder may hold several scripts
    @($out | Sort-Object Source -Unique)
}

function Invoke-WbBackup {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Config, [string[]]$Only, [switch]$NoPrompt)

    $dest = $Config.Destination
    $meta = Join-Path $dest '_meta'
    [void][IO.Directory]::CreateDirectory($meta)
    $script:WbLogFile = Join-Path $meta 'backup.log'
    Set-Content -LiteralPath $script:WbLogFile -Value "WinBackup $script:WbVersion, started $(Get-Date -Format s) on $env:COMPUTERNAME" -Encoding UTF8
    $rcLog = Join-Path $meta 'robocopy.log'
    if (Test-Path -LiteralPath $rcLog) { Remove-Item -LiteralPath $rcLog -Force }

    $ctx = @{
        Destination  = $dest
        SmallLimit   = [long]$Config.SmallDirLimitMB * 1MB
        SkipPrefixes = @(Get-WbDirPrefix $dest)
        DupIndex     = @{}
        Failed       = New-Object System.Collections.Generic.List[string]
        Stats        = @{ DedupFiles = 0 }
        RobocopyLog  = $rcLog
    }
    $records = New-Object System.Collections.Generic.List[object]
    $registry = New-Object System.Collections.Generic.List[object]

    try {
        if ($Config.GitRoots) {
            Write-WbLog "`n== Git: work that exists only on this PC ==" Head
            $git = @(Get-WbGitReport -Roots $Config.GitRoots)
            if ($git.Count) { $git | ForEach-Object { Write-WbLog ("  {0}: {1} uncommitted, {2} unpushed (copied anyway)" -f $_.Repo, $_.Uncommitted, $_.Unpushed) Warn } }
            else { Write-WbLog '  all repositories are committed and pushed' Dim }
        }

        if ($Config.Backup_old) {
            Write-WbLog "`n== Indexing older backups ==" Head
            $ctx.DupIndex = New-WbDupIndex -Roots $Config.Backup_old -Exclude (@($Config.Backup_old_exclude) + $dest) -MaxFileBytes $ctx.SmallLimit
            Write-WbLog "  $($ctx.DupIndex.Count) files indexed" Dim
        }

        Write-WbLog "`n== Items ==" Head
        $entries = @(Resolve-WbEntries -Config $Config -Only $Only)
        foreach ($e in $entries) { $records.Add((Invoke-WbEntry -Entry $e -Ctx $ctx)) }

        if (-not $Only) {
            if ($Config.Autostart) {
                Write-WbLog "`n== Autostart ==" Head
                foreach ($e in Get-WbAutostartEntries -Config $Config -Entries $entries) { $records.Add((Invoke-WbEntry -Entry $e -Ctx $ctx)) }
                foreach ($k in @(@{ Name = 'Run-User'; Key = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' },
                                 @{ Name = 'Run-Machine'; Key = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' })) {
                    if (Export-WbRegistryKey $k.Key (Join-Path $dest "_registry\$($k.Name).reg")) { $registry.Add(@{ name = $k.Name; key = $k.Key; file = "_registry\$($k.Name).reg" }) }
                }
                $n = Export-WbScheduledTasks (Join-Path $dest '_tasks')
                Write-WbLog "  run keys exported, $n scheduled tasks exported to _tasks" Dim
            }

            if ($Config.Registry) {
                Write-WbLog "`n== Registry ==" Head
                foreach ($r in $Config.Registry) {
                    $file = "_registry\$($r.Name).reg"
                    if (Export-WbRegistryKey $r.Key (Join-Path $dest $file)) {
                        Write-WbLog "reg : $($r.Key)"
                        $registry.Add(@{ name = $r.Name; key = $r.Key; file = $file })
                    } else { Write-WbLog "  skip (not found): $($r.Key)" Dim }
                }
            }

            if ($Config.AppList) {
                Write-WbLog "`n== Installed apps ==" Head
                Export-WbAppList $meta
                Write-WbLog '  _meta\installed_apps.csv, store_apps.csv, winget.json' Dim
            }

            if ($Config.PostgreSQL -and $Config.PostgreSQL['Enabled']) {
                Write-WbLog "`n== PostgreSQL ==" Head
                if (-not (Invoke-WbPgDump -Pg $Config.PostgreSQL -OutFile (Join-Path $dest '_postgres\all.sql') -NoPrompt:$NoPrompt)) { $ctx.Failed.Add('PostgreSQL') }
            }
        }
    } finally {
        $manifest = [ordered]@{
            tool     = "WinBackup $script:WbVersion"
            created  = (Get-Date -Format s)
            computer = $env:COMPUTERNAME
            entries  = $records
            registry = $registry
        }
        $manifestPath = Join-Path $dest 'manifest.json'
        if ($Only -and (Test-Path -LiteralPath $manifestPath)) {
            # partial run: keep the other items of the previous manifest
            $old = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $keep = @($old.entries | Where-Object { -not (Test-WbNameMatch $_.item $Only) })
            $manifest.entries = @($keep) + @($records)
            $manifest.registry = $old.registry
        }
        $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    }

    $size = (Get-WbFileList -Root $dest).TotalBytes
    Write-WbLog "`n== Done ==" Head
    Write-WbLog "Backup: $dest ($(Format-WbSize $size))" Ok
    if ($ctx.Stats.DedupFiles) { Write-WbLog "Skipped $($ctx.Stats.DedupFiles) files that older backups already hold (listed in manifest.json)" Ok }
    if ($ctx.Failed.Count) {
        Write-WbLog 'Problems with:' Error
        $ctx.Failed | Sort-Object -Unique | ForEach-Object { Write-WbLog "  $_" Error }
        Write-WbLog 'Usually the app was running and locked its files. Close it and run backup again: only missing files are copied.' Error
    } else { Write-WbLog 'All items copied without errors.' Ok }
    $script:WbLogFile = $null
    $ctx.Failed.Count -eq 0
}

function Show-WbPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Config, [string[]]$Only)
    $limit = [long]$Config.SmallDirLimitMB * 1MB
    $skip = @(Get-WbDirPrefix $Config.Destination)
    $index = @{}
    if ($Config.Backup_old) {
        Write-WbLog 'Indexing older backups...' Dim
        $index = New-WbDupIndex -Roots $Config.Backup_old -Exclude (@($Config.Backup_old_exclude) + $Config.Destination) -MaxFileBytes $limit
    }
    Write-WbLog "Destination: $($Config.Destination)`n" Head
    $total = [long]0
    $entries = @(Resolve-WbEntries -Config $Config -Only $Only)
    if (-not $Only -and $Config.Autostart) { $entries += @(Get-WbAutostartEntries -Config $Config -Entries $entries) }
    # measure every entry, then print one line per item and source folder
    $rows = foreach ($e in $entries) {
        $size = [long]0; $dup = $false
        if ($e.Kind -eq 'file') {
            $f = Get-Item -LiteralPath $e.Source -Force
            $size = $f.Length
            $dup = [bool]($index.Count -and ($k = Get-WbDupKey $f) -and $index.ContainsKey($k))
        } elseif ($e.Kind -eq 'dir') {
            $scan = Get-WbFileList -Root $e.Source -SkipDirNames $e.Exclude -SkipFilePatterns $e.ExcludeFiles -SkipPrefixes $skip
            $size = $scan.TotalBytes
            if ($index.Count -and $size -gt 0 -and $size -le $limit) {
                $dup = -not ($scan.Files | Where-Object { $_.Length -gt 0 -and -not (($k = Get-WbDupKey $_) -and $index.ContainsKey($k)) } | Select-Object -First 1)
            }
        }
        $group = if ($e.Kind -ne 'missing' -and $e.Stored -and ($e.Stored -split '\\').Count -gt 1 -and $e.Item -ne '_autostart') { Split-Path $e.Source -Parent } else { $e.Source }
        [pscustomobject]@{ Item = $e.Item; Kind = $e.Kind; Source = $e.Source; Group = $group; Size = $size; Dup = $dup }
    }
    # one line per item and source folder, biggest first; already saved and missing ones at the end
    $lines = foreach ($g in @($rows | Group-Object Item, Group)) {
        $r = @($g.Group)
        $first = $r[0]
        $new = @($r | Where-Object { -not $_.Dup })
        $all = [long](($r | Measure-Object Size -Sum).Sum)
        $newBytes = [long](($new | Measure-Object Size -Sum).Sum)
        $where = if ($r.Count -gt 1) { "$(Format-WbHomePath $first.Group)  ($($r.Count) entries)" } else { Format-WbHomePath $first.Source }
        if ($first.Kind -eq 'missing') {
            [pscustomobject]@{ Rank = 2; Size = 0; New = 0; Level = 'Dim'; Text = ("  {0,-22} {1,10}   {2}" -f $first.Item, 'not found', $where) }
        } elseif (-not $new.Count) {
            [pscustomobject]@{ Rank = 1; Size = $all; New = 0; Level = 'Dim'; Text = ("  {0,-22} {1,10}   {2}  (already saved)" -f $first.Item, (Format-WbSize $all), $where) }
        } else {
            $note = if ($new.Count -lt $r.Count) { "  ($($r.Count - $new.Count) already saved)" } else { '' }
            [pscustomobject]@{ Rank = 0; Size = $newBytes; New = $newBytes; Level = 'Info'; Text = ("  {0,-22} {1,10}   {2}{3}" -f $first.Item, (Format-WbSize $newBytes), $where, $note) }
        }
    }
    foreach ($l in @($lines | Sort-Object Rank, @{ Expression = 'Size'; Descending = $true })) {
        $total += $l.New
        Write-WbLog $l.Text $l.Level
    }
    foreach ($r in $(if ($Only) { @() } else { $Config.Registry })) {
        $exists = Test-Path -LiteralPath ('Registry::' + $r.Key)
        Write-WbLog ("  {0,-22} {1,10}   {2}" -f $r.Name, $(if ($exists) { 'registry' } else { 'not found' }), $r.Key) $(if ($exists) { 'Info' } else { 'Dim' })
    }
    Write-WbLog "`nAbout $(Format-WbSize $total) to copy (less on repeat runs: only changes are copied)." Ok
    if ($Config.GitRoots) {
        $git = @(Get-WbGitReport -Roots $Config.GitRoots)
        foreach ($g in $git) { Write-WbLog ("  git: {0}: {1} uncommitted, {2} unpushed" -f (Format-WbHomePath $g.Repo), $g.Uncommitted, $g.Unpushed) Warn }
    }
}

function Invoke-WbRestore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$BackupPath,
        [string[]]$Only,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ImportRegistry
    )
    $manifestPath = Join-Path $BackupPath 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath)) { throw "No manifest.json in $BackupPath. Is this a WinBackup folder?" }
    $m = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Write-WbLog "Restoring from $BackupPath ($($m.tool), $($m.created), $($m.computer))$(if ($DryRun) { ' - DRY RUN, nothing is written' })" Head
    $failed = 0

    foreach ($e in @($m.entries)) {
        if ($Only -and -not (Test-WbNameMatch $e.item $Only)) { continue }
        if ($e.status -eq 'missing') { continue }
        $target = Expand-WbPath $e.source

        if ($e.status -eq 'dedup') {
            foreach ($d in @($e.dedup)) {
                $to = Expand-WbPath $d.file
                if (-not $d.copy) {
                    if (-not $DryRun -and -not (Test-Path -LiteralPath $to)) {
                        [void][IO.Directory]::CreateDirectory((Split-Path $to -Parent)); [IO.File]::WriteAllBytes($to, @())
                    }
                    continue
                }
                if (-not (Test-Path -LiteralPath $d.copy)) { Write-WbLog "  MISSING old copy $($d.copy) for $to" Error; $failed++; continue }
                $failed += [int](-not (Restore-WbFile -From $d.copy -To $to -DryRun:$DryRun -Force:$Force))
            }
            continue
        }

        $from = Join-Path $BackupPath $e.stored
        if (-not (Test-Path -LiteralPath $from)) { Write-WbLog "  MISSING in backup: $($e.stored)" Error; $failed++; continue }
        if ($e.kind -eq 'file') {
            $failed += [int](-not (Restore-WbFile -From $from -To $target -DryRun:$DryRun -Force:$Force))
        } else {
            $rc = Invoke-WbRobocopy -Source $from -Target $target -ListOnly:$DryRun -SkipNewerAtTarget:(-not $Force)
            if ($rc.ExitCode -ge 8) { Write-WbLog "  ERROR restoring $target (robocopy $($rc.ExitCode))" Error; $failed++ }
            elseif ($DryRun) {
                $n = @($rc.Output | Where-Object { $_.Trim() }).Count
                Write-WbLog ("would restore {0,5} files -> {1}" -f $n, $target)
            } else { Write-WbLog "dir : $target" }
        }
    }

    $regs = @($m.registry | Where-Object { $_ })
    if ($regs.Count) {
        Write-WbLog "`nRegistry exports:" Head
        foreach ($r in $regs) {
            $file = Join-Path $BackupPath $r.file
            if ($ImportRegistry -and -not $DryRun) {
                & reg.exe import $file 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0) { Write-WbLog "  imported $($r.key)" Ok } else { Write-WbLog "  FAILED $($r.key) (HKLM keys need an elevated shell)" Error; $failed++ }
            } else { Write-WbLog "  reg import `"$file`"" }
        }
        if (-not $ImportRegistry) { Write-WbLog '  (not imported: run the lines above, or restore again with -ImportRegistry)' Dim }
    }
    $tasks = Join-Path $BackupPath '_tasks'
    if (Test-Path -LiteralPath $tasks) {
        Write-WbLog "`nScheduled tasks are in $tasks. Recreate the ones you need with:" Head
        Write-WbLog '  schtasks /create /tn "<name>" /xml "<file.xml>"'
    }
    if (Test-Path -LiteralPath (Join-Path $BackupPath '_meta\winget.json')) {
        Write-WbLog "`nReinstall apps: winget import -i `"$(Join-Path $BackupPath '_meta\winget.json')`"" Head
    }
    if ($failed) { Write-WbLog "`n$failed problem(s), see above." Error } else { Write-WbLog "`nDone." Ok }
    $failed -eq 0
}

function Restore-WbFile([string]$From, [string]$To, [switch]$DryRun, [switch]$Force) {
    $t = Get-Item -LiteralPath $To -Force -ErrorAction SilentlyContinue
    $s = Get-Item -LiteralPath $From -Force
    if ($t -and -not $Force -and $t.LastWriteTimeUtc -gt $s.LastWriteTimeUtc) { Write-WbLog "  kept (newer on disk): $To" Dim; return $true }
    if ($t -and $t.Length -eq $s.Length -and $t.LastWriteTimeUtc -eq $s.LastWriteTimeUtc) { return $true }
    if ($DryRun) { Write-WbLog "would restore file -> $To"; return $true }
    try { [void](Copy-WbFile $From $To); Write-WbLog "file: $To"; $true }
    catch { Write-WbLog "  ERROR restoring $To : $($_.Exception.Message)" Error; $false }
}

# ---- init: write a starter config, from the apps found on this PC

function ConvertTo-WbPsd1Value($Value) {
    if ($null -eq $Value) { return '$null' }
    if ($Value -is [bool]) { if ($Value) { return '$true' } else { return '$false' } }
    if ($Value -is [int] -or $Value -is [long]) { return "$Value" }
    if ($Value -is [string]) { return "'" + $Value.Replace("'", "''") + "'" }
    if ($Value -is [array]) { return '@(' + ((@($Value) | ForEach-Object { ConvertTo-WbPsd1Value $_ }) -join ', ') + ')' }
    throw "Unsupported value type: $($Value.GetType().Name)"
}

function ConvertTo-WbPsd1Entry([hashtable]$Entry, [string[]]$Keys) {
    $parts = foreach ($k in $Keys) { if ($Entry.ContainsKey($k) -and $null -ne $Entry[$k]) { "$k = $(ConvertTo-WbPsd1Value $Entry[$k])" } }
    '@{ ' + ($parts -join '; ') + ' }'
}

function Test-WbCatalogPresent([string]$Path) {
    $p = Expand-WbPath $Path
    if ([Management.Automation.WildcardPattern]::ContainsWildcardCharacters($p)) { return [bool](Get-Item -Path $p -Force -ErrorAction SilentlyContinue) }
    Test-Path -LiteralPath $p
}

function New-WbConfigFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$CatalogPath,
        [string]$Destination = 'D:\Backups\WinBackup',
        [switch]$Force
    )
    if ((Test-Path -LiteralPath $Path) -and -not $Force) { throw "$Path already exists. Use -Force to overwrite." }
    $Destination = ConvertTo-WbCleanPath $Destination
    $catalog = Import-PowerShellDataFile -LiteralPath $CatalogPath
    $itemKeys = 'Name', 'Path', 'Only', 'Exclude', 'ExcludeFiles'
    $sb = New-Object System.Text.StringBuilder
    $line = { param($t) [void]$sb.AppendLine($t) }

    & $line "# WinBackup config, generated $(Get-Date -Format 'yyyy-MM-dd') by 'winbackup init'."
    & $line '# Paths may use %USERPROFILE%, %APPDATA%, %LOCALAPPDATA%, %ProgramData% and other environment variables.'
    & $line '# Commented-out items were found on this PC but are usually not worth saving: uncomment to include.'
    & $line '@{'
    & $line '    # Where backups go. Put it on another drive than C:.'
    & $line "    Destination = $(ConvertTo-WbPsd1Value $Destination)"
    & $line ''
    & $line '    # Older backups to compare against: small files already there (same name and content) are not copied again.'
    & $line '    # Backup_old         = @(''D:\Backups'')'
    & $line '    # Backup_old_exclude = @(''D:\Backups\Old-full-copy'')'
    & $line ''
    & $line '    # Folders under these paths are checked for uncommitted or unpushed git work before the backup.'
    & $line "    GitRoots = @('%USERPROFILE%\source')"
    & $line ''
    & $line '    Autostart = $true   # startup folders, Run keys, scheduled tasks and the scripts they launch'
    & $line '    AppList   = $true   # installed_apps.csv, store_apps.csv and winget.json'
    & $line '    PostgreSQL = @{ Enabled = $false; User = ''postgres''; Host = ''localhost'' }'
    & $line ''
    & $line '    Items = @('
    foreach ($group in $catalog.Groups) {
        $present = @($group.Items | Where-Object { Test-WbCatalogPresent $_.Path })
        if (-not $present.Count) { continue }
        & $line "        # --- $($group.Title)"
        foreach ($it in $present) {
            $prefix = if ($it.ContainsKey('Optional') -and $it.Optional) { '        # ' } else { '        ' }
            if ($it.ContainsKey('Note') -and $it.Note) { & $line "        # $($it.Note)" }
            & $line ($prefix + (ConvertTo-WbPsd1Entry $it $itemKeys))
        }
    }
    & $line '    )'
    & $line ''
    & $line '    Registry = @('
    foreach ($r in @($catalog.Registry)) {
        if (Test-Path -LiteralPath ('Registry::' + $r.Key)) { & $line ('        ' + (ConvertTo-WbPsd1Entry $r @('Name', 'Key'))) }
    }
    & $line '    )'
    & $line '}'

    [void][IO.Directory]::CreateDirectory((Split-Path ([IO.Path]::GetFullPath($Path)) -Parent))
    Set-Content -LiteralPath $Path -Value $sb.ToString() -Encoding UTF8
    # make sure what we wrote loads back
    [void](Import-WbConfig -Path $Path)
    $Path
}

# Fixed drive other than the system one with the most free space, so a reinstall cannot wipe the backup.
function Get-WbDefaultDestination {
    $sys = $env:SystemDrive.TrimEnd('\')
    $drive = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceID -ne $sys } | Sort-Object FreeSpace -Descending | Select-Object -First 1
    $root = if ($drive) { $drive.DeviceID } else { $sys }
    "$root\WinBackup"
}

# ---- settings screen: read and change a config file in place, keeping its comments

# Items in the Items = @( ... ) block, including commented-out ones. An item may span several lines.
function Get-WbConfigItemLines {
    param([Parameter(Mandatory)][string]$Path)
    $lines = [IO.File]::ReadAllLines($Path)
    $inItems = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = $lines[$i]
        if (-not $inItems) { if ($t -match '^\s*Items\s*=\s*@\(') { $inItems = $true }; continue }
        if ($t -match '^\s*\)\s*$') { break }
        $m = [regex]::Match($t, "^(\s*)(#\s*)?@\{\s*Name\s*=\s*'([^']+)'.*Path\s*=\s*'([^']*)'")
        if (-not $m.Success) { continue }
        # find the line that closes this item
        $depth = 0; $end = $i
        for ($j = $i; $j -lt $lines.Count; $j++) {
            $code = $lines[$j] -replace "'[^']*'", ''
            $depth += ([regex]::Matches($code, '\{')).Count - ([regex]::Matches($code, '\}')).Count
            if ($depth -le 0) { $end = $j; break }
        }
        [pscustomobject]@{ Name = $m.Groups[3].Value; Path = $m.Groups[4].Value; Enabled = -not $m.Groups[2].Success; Start = $i; End = $end }
        $i = $end
    }
}

function Set-WbConfigItemEnabled {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name, [bool]$Enabled)
    $item = Get-WbConfigItemLines -Path $Path | Where-Object Name -eq $Name | Select-Object -First 1
    if (-not $item) { throw "No item '$Name' in $Path" }
    if ($item.Enabled -eq $Enabled) { return }
    $lines = [IO.File]::ReadAllLines($Path)
    for ($k = $item.Start; $k -le $item.End; $k++) {
        if ($Enabled) { $lines[$k] = $lines[$k] -replace '^(\s*)#\s?', '$1' }
        else { $lines[$k] = $lines[$k] -replace '^(\s*)', '$1# ' }
    }
    [IO.File]::WriteAllLines($Path, $lines, (New-Object Text.UTF8Encoding $true))
    [void](Import-WbConfig -Path $Path)
}

function Set-WbConfigDestination {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Destination)
    $clean = ConvertTo-WbCleanPath $Destination
    $text = [IO.File]::ReadAllText($Path)
    $rx = New-Object regex "(?m)^(\s*Destination\s*=\s*)'[^']*'"
    if (-not $rx.IsMatch($text)) { throw "No Destination line in $Path" }
    $text = $rx.Replace($text, { param($m) $m.Groups[1].Value + "'" + $clean.Replace("'", "''") + "'" }, 1)
    [IO.File]::WriteAllText($Path, $text, (New-Object Text.UTF8Encoding $true))
    [void](Import-WbConfig -Path $Path)
    $clean
}

function Get-WbVersion { $script:WbVersion }

Export-ModuleMember -Function Import-WbConfig, Initialize-WbConfig, Resolve-WbEntries, Invoke-WbBackup, Show-WbPlan, Invoke-WbRestore,
    New-WbConfigFile, Get-WbVersion, ConvertTo-WbTokenPath, Expand-WbPath, Get-WbDupKey, New-WbDupIndex, Get-WbFileList, Get-WbGitReport,
    Format-WbHomePath, ConvertTo-WbCleanPath, Get-WbDefaultDestination, Get-WbConfigItemLines, Set-WbConfigItemEnabled, Set-WbConfigDestination

