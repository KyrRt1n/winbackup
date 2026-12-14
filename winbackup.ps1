#Requires -Version 5.1
<#
.SYNOPSIS
    Backs up configs and files before a Windows reinstall, and restores them after.

.DESCRIPTION
    Run without arguments for the interactive menu, or use a command:

      winbackup plan                 show what would be backed up and how big it is
      winbackup backup               run the backup (repeat runs copy only changes)
      winbackup restore [-DryRun]    put files back where they came from
      winbackup init                 create a config with the apps found on this PC
      winbackup version

    The config is looked up in this order:
      -Config <path>, $env:WINBACKUP_CONFIG, winbackup.local.psd1 next to this script,
      %USERPROFILE%\.config\winbackup\config.psd1

.EXAMPLE
    winbackup init -Destination 'D:\Backups\PC'
.EXAMPLE
    winbackup backup -Only Zen, CopyQ
.EXAMPLE
    winbackup restore -From 'D:\Backups\PC' -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('menu', 'plan', 'backup', 'restore', 'init', 'version', 'help')]
    [string]$Command = 'menu',

    # Path to the .psd1 config.
    [string]$Config,

    # Only these items (names from the config, wildcards allowed).
    [string[]]$Only,

    # restore: backup folder to restore from (default: Destination from the config).
    [string]$From,

    # init: where backups should go.
    [string]$Destination,

    # restore: show what would be restored, write nothing.
    [switch]$DryRun,

    # restore: overwrite files that are newer on disk. init: overwrite an existing config.
    [switch]$Force,

    # restore: also import the saved .reg files.
    [switch]$ImportRegistry,

    # backup: never ask questions (skips the PostgreSQL dump).
    [switch]$NoPrompt
)

$ErrorActionPreference = 'Stop'
# "-Only a,b" arrives as one string when started with powershell -File
if ($Only) { $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
Import-Module (Join-Path $PSScriptRoot 'src\WinBackup.psm1') -Force
$CatalogPath = Join-Path $PSScriptRoot 'config\catalog.psd1'
$UserConfigPath = Join-Path $env:USERPROFILE '.config\winbackup\config.psd1'

function Find-ConfigPath {
    if ($Config) { return $Config }
    if ($env:WINBACKUP_CONFIG) { return $env:WINBACKUP_CONFIG }
    $local = Join-Path $PSScriptRoot 'winbackup.local.psd1'
    if (Test-Path -LiteralPath $local) { return $local }
    $UserConfigPath
}

$RuleIndent = 7
$RuleWidth = 62
$Rule = (' ' * $RuleIndent) + ('_' * $RuleWidth)
$SubRule = '             ' + ('_' * 50)

# Creates a config from the apps found on this PC when there is none yet. Returns a message, or $null.
function Initialize-ConfigIfMissing([string]$CfgPath) {
    if (Test-Path -LiteralPath $CfgPath) { return $null }
    $dest = Get-WbDefaultDestination
    [void](New-WbConfigFile -Path $CfgPath -CatalogPath $CatalogPath -Destination $dest)
    $n = @(Get-WbConfigItemLines -Path $CfgPath | Where-Object Enabled).Count
    "No config found, so I made one with $n items found on this PC. Backups go to $dest."
}

function Write-Centered([string]$Text, [string]$Color = 'White') {
    $pad = $RuleIndent + [Math]::Max(0, [int][Math]::Floor(($RuleWidth - $Text.Length) / 2))
    Write-Host ((' ' * $pad) + $Text) -ForegroundColor $Color
}

function Write-MenuLine([string]$Key, [string]$Name, [string]$Hint, [string]$Color = 'Gray') {
    Write-Host ('             [{0}] ' -f $Key) -ForegroundColor Cyan -NoNewline
    if ($Hint) {
        Write-Host ('{0,-14}' -f $Name) -ForegroundColor $Color -NoNewline
        Write-Host "- $Hint" -ForegroundColor DarkGray
    } else { Write-Host $Name -ForegroundColor $Color }
}

function Get-FreeSpaceText([string]$Path) {
    $root = [IO.Path]::GetPathRoot($Path)
    $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($root.TrimEnd('\'))'" -ErrorAction SilentlyContinue
    if ($d) { '{0:N0} GB free' -f ($d.FreeSpace / 1GB) } else { 'drive not found' }
}

function Show-Settings([string]$CfgPath) {
    $msg = $null
    while ($true) {
        $cfg = Import-WbConfig $CfgPath
        $items = @(Get-WbConfigItemLines -Path $CfgPath)
        Clear-Host
        Write-Host ''
        Write-Host $Rule -ForegroundColor DarkGray
        Write-Host ''
        Write-Centered 'Settings'
        Write-Host ''
        Write-Host '   Backups go to   ' -ForegroundColor DarkGray -NoNewline
        Write-Host $cfg.Destination -ForegroundColor White -NoNewline
        Write-Host "   ($(Get-FreeSpaceText $cfg.Destination))" -ForegroundColor DarkGray
        Write-Host '   Config file     ' -ForegroundColor DarkGray -NoNewline
        Write-Host (Format-WbHomePath $CfgPath) -ForegroundColor Gray
        Write-Host ''
        Write-Host '   What gets backed up:' -ForegroundColor Gray
        Write-Host ''
        $half = [int][Math]::Ceiling($items.Count / 2)
        for ($row = 0; $row -lt $half; $row++) {
            foreach ($col in 0, 1) {
                $i = $row + $col * $half
                if ($i -ge $items.Count) { continue }
                $it = $items[$i]
                $found = Test-WbItemPresent $it.Path
                $mark = if ($it.Enabled) { '[x]' } else { '[ ]' }
                $color = if (-not $it.Enabled) { 'DarkGray' } elseif ($found) { 'White' } else { 'DarkYellow' }
                Write-Host ('   {0,3} ' -f ($i + 1)) -ForegroundColor Cyan -NoNewline
                Write-Host "$mark " -ForegroundColor $(if ($it.Enabled) { 'Green' } else { 'DarkGray' }) -NoNewline
                Write-Host ('{0,-24}' -f $(if ($it.Name.Length -gt 23) { $it.Name.Substring(0, 22) + '~' } else { $it.Name })) -ForegroundColor $color -NoNewline
            }
            Write-Host ''
        }
        Write-Host ''
        Write-Host '   [x] saved   [ ] skipped   ' -ForegroundColor DarkGray -NoNewline
        Write-Host 'yellow' -ForegroundColor DarkYellow -NoNewline
        Write-Host ' = not on this PC' -ForegroundColor DarkGray
        Write-Host $Rule -ForegroundColor DarkGray
        Write-Host ''
        if ($msg) { Write-Host "   $msg" -ForegroundColor Green; Write-Host ''; $msg = $null }
        Write-Host '   Number(s) to switch items on/off, e.g. 3 or 3,7,12' -ForegroundColor Gray
        Write-Host '   D = change where backups go   N = open the file in Notepad   Enter = back' -ForegroundColor Gray
        $in = (Read-Host '   >').Trim()
        if (-not $in) { return }
        try {
            if ($in -match '^[dD]$') {
                $new = Read-Host '   New backup folder'
                if ($new) { $msg = "Backups now go to $(Set-WbConfigDestination -Path $CfgPath -Destination $new)" }
            } elseif ($in -match '^[nN]$') {
                Start-Process notepad.exe -ArgumentList "`"$CfgPath`""
            } elseif ($in -match '^[\d,\s]+$') {
                $names = foreach ($n in ($in -split '[,\s]+' | Where-Object { $_ })) {
                    $idx = [int]$n - 1
                    if ($idx -lt 0 -or $idx -ge $items.Count) { throw "There is no item $n." }
                    $it = $items[$idx]
                    Set-WbConfigItemEnabled -Path $CfgPath -Name $it.Name -Enabled (-not $it.Enabled)
                    "$($it.Name) $(if ($it.Enabled) { 'off' } else { 'on' })"
                }
                $msg = ($names -join ', ')
            } else { $msg = $null; Write-Host '   ?' }
        } catch { $msg = $null; Write-Host "   $($_.Exception.Message)" -ForegroundColor Red; Start-Sleep -Seconds 2 }
    }
}

function Test-WbItemPresent([string]$Path) {
    $p = Expand-WbPath $Path
    if ([Management.Automation.WildcardPattern]::ContainsWildcardCharacters($p)) { return [bool](Get-Item -Path $p -Force -ErrorAction SilentlyContinue) }
    Test-Path -LiteralPath $p
}

function Read-MenuKey([string]$Allowed) {
    Write-Host ("         Choose a menu option using your keyboard [{0}] : " -f (($Allowed.ToCharArray()) -join ',')) -ForegroundColor Green -NoNewline
    while ($true) {
        $k = [Console]::ReadKey($true).KeyChar
        if ($Allowed.IndexOf($k) -ge 0) { Write-Host $k; return [string]$k }
    }
}

function Show-Menu([string]$CfgPath) {
    $notice = Initialize-ConfigIfMissing $CfgPath
    while ($true) {
        $skipPause = $false
        Clear-Host
        $Host.UI.RawUI.WindowTitle = "WinBackup $(Get-WbVersion)"
        $dest = $(try { (Import-WbConfig $CfgPath).Destination } catch { '(config has an error: ' + $_.Exception.Message + ')' })
        Write-Host ''
        Write-Host $Rule -ForegroundColor DarkGray
        Write-Host ''
        Write-Centered "WinBackup $(Get-WbVersion)"
        Write-Centered 'backup before reinstalling Windows' 'DarkGray'
        Write-Host ''
        Write-Host "             Backups go to: $dest" -ForegroundColor DarkGray
        if ($notice) {
            Write-Host "             $notice" -ForegroundColor Green
            Write-Host '             Check what is included in [5] Settings.' -ForegroundColor Green
            $notice = $null
        }
        Write-Host ''
        Write-MenuLine 1 'Plan' 'what will be saved, and how big'
        Write-MenuLine 2 'Backup' 'save everything now' 'White'
        Write-MenuLine 3 'Restore' 'put files back (dry run first)'
        Write-Host $SubRule -ForegroundColor DarkGray
        Write-Host ''
        Write-MenuLine 4 'Rescan apps' 'rebuild the list from apps on this PC'
        Write-MenuLine 5 'Settings' 'what to back up, and where'
        Write-MenuLine 6 'Open backup' 'open the backup folder'
        Write-Host $SubRule -ForegroundColor DarkGray
        Write-Host ''
        Write-MenuLine 0 'Exit' ''
        Write-Host $Rule -ForegroundColor DarkGray
        Write-Host ''
        $choice = Read-MenuKey '1234560'
        Write-Host ''
        try {
            switch ($choice) {
                '1' { Show-WbPlan -Config (Import-WbConfig $CfgPath) }
                '2' { [void](Invoke-WbBackup -Config (Import-WbConfig $CfgPath)) }
                '3' {
                    $cfg = Import-WbConfig $CfgPath
                    [void](Invoke-WbRestore -BackupPath $cfg.Destination -DryRun)
                    if ((Read-Host "`n   Restore for real? Newer files on disk are kept. [y/N]") -match '^[yY]') {
                        [void](Invoke-WbRestore -BackupPath $cfg.Destination)
                    }
                }
                '4' {
                    Write-Host '   This rebuilds the item list from the apps on this PC. Your on/off choices and' -ForegroundColor Gray
                    Write-Host '   manual edits are replaced; the backup folder stays the same.' -ForegroundColor Gray
                    if ((Read-Host '   Continue? [y/N]') -notmatch '^[yY]') { break }
                    $keep = (Import-WbConfig $CfgPath).Destination
                    [void](New-WbConfigFile -Path $CfgPath -CatalogPath $CatalogPath -Destination $keep -Force)
                    $n = @(Get-WbConfigItemLines -Path $CfgPath | Where-Object Enabled).Count
                    Write-Host "   Done: $n items. See them in [5] Settings." -ForegroundColor Green
                }
                '5' { Show-Settings $CfgPath; $skipPause = $true }
                '6' {
                    $cfg = Import-WbConfig $CfgPath
                    if (Test-Path -LiteralPath $cfg.Destination) { Start-Process explorer.exe -ArgumentList "`"$($cfg.Destination)`""; $skipPause = $true }
                    else { Write-Host '   No backup yet.' -ForegroundColor Magenta }
                }
                '0' { return }
            }
        } catch { Write-Host "   $($_.Exception.Message)" -ForegroundColor Red; $skipPause = $false }
        if ($skipPause) { continue }
        Write-Host ''
        Write-Host '         Press any key to return to the menu...' -ForegroundColor DarkGray
        [void][Console]::ReadKey($true)
    }
}

$cfgPath = Find-ConfigPath
$exit = 0
try {
    switch ($Command) {
        'menu' { Show-Menu $cfgPath }
        'plan' {
            $n = Initialize-ConfigIfMissing $cfgPath
            if ($n) { Write-Host "$n`nConfig: $cfgPath`n" -ForegroundColor Green }
            Show-WbPlan -Config (Import-WbConfig $cfgPath) -Only $Only
        }
        'backup' {
            $n = Initialize-ConfigIfMissing $cfgPath
            if ($n) { Write-Host "$n`nConfig: $cfgPath`n" -ForegroundColor Green }
            if (-not (Invoke-WbBackup -Config (Import-WbConfig $cfgPath) -Only $Only -NoPrompt:$NoPrompt)) { $exit = 1 }
        }
        'restore' {
            $src = if ($From) { $From } else { (Import-WbConfig $cfgPath).Destination }
            if (-not (Invoke-WbRestore -BackupPath $src -Only $Only -DryRun:$DryRun -Force:$Force -ImportRegistry:$ImportRegistry)) { $exit = 1 }
        }
        'init' {
            $dest = if ($Destination) { $Destination } else { Get-WbDefaultDestination }
            $p = New-WbConfigFile -Path $cfgPath -CatalogPath $CatalogPath -Destination $dest -Force:$Force
            Write-Host "Created $p" -ForegroundColor Green
            Write-Host 'Review it, then run: winbackup plan' -ForegroundColor Gray
        }
        'version' { Get-WbVersion }
        'help' { Get-Help $PSCommandPath -Detailed }
    }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    $exit = 2
}
exit $exit
