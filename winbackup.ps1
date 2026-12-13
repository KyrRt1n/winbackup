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

$Rule = '       ' + ('_' * 62)
$SubRule = '             ' + ('_' * 50)

function Write-MenuLine([string]$Key, [string]$Name, [string]$Hint, [string]$Color = 'Gray') {
    Write-Host ('             [{0}] ' -f $Key) -ForegroundColor Cyan -NoNewline
    Write-Host ('{0,-14}' -f $Name) -ForegroundColor $Color -NoNewline
    Write-Host "- $Hint" -ForegroundColor DarkGray
}

function Read-MenuKey([string]$Allowed) {
    Write-Host ("         Choose a menu option using your keyboard [{0}] : " -f (($Allowed.ToCharArray()) -join ',')) -ForegroundColor Green -NoNewline
    while ($true) {
        $k = [Console]::ReadKey($true).KeyChar
        if ($Allowed.IndexOf($k) -ge 0) { Write-Host $k; return [string]$k }
    }
}

function Show-Menu([string]$CfgPath) {
    while ($true) {
        $hasCfg = Test-Path -LiteralPath $CfgPath
        Clear-Host
        $Host.UI.RawUI.WindowTitle = "WinBackup $(Get-WbVersion)"
        Write-Host ''
        Write-Host $Rule -ForegroundColor DarkGray
        Write-Host ''
        Write-Host "                 WinBackup $(Get-WbVersion)" -ForegroundColor White -NoNewline
        Write-Host '  -  backup before reinstalling Windows' -ForegroundColor DarkGray
        Write-Host ''
        Write-Host "             Config: $CfgPath" -ForegroundColor DarkGray
        if (-not $hasCfg) { Write-Host '             No config yet: start with [4]' -ForegroundColor Magenta }
        Write-Host ''
        Write-MenuLine 1 'Plan' 'what will be saved, and how big'
        Write-MenuLine 2 'Backup' 'save everything now' 'White'
        Write-MenuLine 3 'Restore' 'put files back (dry run first)'
        Write-Host $SubRule -ForegroundColor DarkGray
        Write-Host ''
        Write-MenuLine 4 'Init' 'create a config from apps on this PC'
        Write-MenuLine 5 'Edit config' 'open it in Notepad'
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
                    $dest = Read-Host '   Backup destination (e.g. D:\Backups\PC)'
                    if (-not $dest) { Write-Host '   cancelled' -ForegroundColor DarkGray; break }
                    if ($hasCfg -and (Read-Host '   A config exists. Overwrite it? [y/N]') -notmatch '^[yY]') { break }
                    $p = New-WbConfigFile -Path $CfgPath -CatalogPath $CatalogPath -Destination $dest -Force:$hasCfg
                    Write-Host "   Created $p. Review it with [5], then check it with [1]." -ForegroundColor Green
                }
                '5' { if ($hasCfg) { Start-Process notepad.exe -ArgumentList "`"$CfgPath`"" } else { Write-Host '   No config yet.' -ForegroundColor Magenta } }
                '6' {
                    $cfg = Import-WbConfig $CfgPath
                    if (Test-Path -LiteralPath $cfg.Destination) { Start-Process explorer.exe -ArgumentList "`"$($cfg.Destination)`"" }
                    else { Write-Host '   No backup yet.' -ForegroundColor Magenta }
                }
                '0' { return }
            }
        } catch { Write-Host "   $($_.Exception.Message)" -ForegroundColor Red }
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
        'plan' { Show-WbPlan -Config (Import-WbConfig $cfgPath) -Only $Only }
        'backup' { if (-not (Invoke-WbBackup -Config (Import-WbConfig $cfgPath) -Only $Only -NoPrompt:$NoPrompt)) { $exit = 1 } }
        'restore' {
            $src = if ($From) { $From } else { (Import-WbConfig $cfgPath).Destination }
            if (-not (Invoke-WbRestore -BackupPath $src -Only $Only -DryRun:$DryRun -Force:$Force -ImportRegistry:$ImportRegistry)) { $exit = 1 }
        }
        'init' {
            $dest = if ($Destination) { $Destination } else { 'D:\Backups\WinBackup' }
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
