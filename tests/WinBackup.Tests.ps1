# Pester 3.4 / 4.x syntax (Windows PowerShell ships 3.4; CI pins 4.10.1).
$repo = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $repo 'src\WinBackup.psm1') -Force

function New-TestTree([string]$Root) {
    $files = @{
        'app\settings.json'          = '{"theme":"dark"}'
        'app\sub\notes.txt'          = 'hello'
        'app\Cache\big.bin'          = 'cache data'
        'app\empty.lock'             = ''
        'profiles\a.default\prefs.js' = 'user_pref("a", 1);'
        'profiles\a.default\cache2\x' = 'junk'
        'profiles\b.work\prefs.js'   = 'user_pref("b", 2);'
        'single.ini'                 = '[x]'
    }
    foreach ($k in $files.Keys) {
        $p = Join-Path $Root $k
        [void](New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force)
        [IO.File]::WriteAllText($p, $files[$k])
    }
}

Describe 'Config' {
    It 'fills defaults and expands Destination' {
        $c = Initialize-WbConfig -Config @{ Destination = '%TEMP%\wb'; Items = @(@{ Name = 'x'; Path = 'C:\x' }) }
        $c.SmallDirLimitMB | Should Be 50
        $c.Destination | Should Be ([IO.Path]::GetFullPath("$env:TEMP\wb"))
    }
    It 'rejects a missing Destination' {
        { Initialize-WbConfig -Config @{ Items = @() } } | Should Throw
    }
    It 'rejects duplicate item names' {
        { Initialize-WbConfig -Config @{ Destination = 'D:\b'; Items = @(@{ Name = 'a'; Path = 'C:\1' }, @{ Name = 'a'; Path = 'C:\2' }) } } | Should Throw
    }
    It 'rejects item names with path characters' {
        { Initialize-WbConfig -Config @{ Destination = 'D:\b'; Items = @(@{ Name = 'a\b'; Path = 'C:\1' }) } } | Should Throw
    }
    It 'loads the shipped example and catalog' {
        { Import-WbConfig -Path (Join-Path $repo 'config\example.psd1') } | Should Not Throw
        { Import-PowerShellDataFile (Join-Path $repo 'config\catalog.psd1') } | Should Not Throw
    }
}

Describe 'Token paths' {
    It 'replaces the longest matching folder with its variable' {
        ConvertTo-WbTokenPath (Join-Path $env:LOCALAPPDATA 'App\x.json') | Should Be '%LOCALAPPDATA%\App\x.json'
        ConvertTo-WbTokenPath (Join-Path $env:USERPROFILE '.gitconfig') | Should Be '%USERPROFILE%\.gitconfig'
    }
    It 'round-trips through Expand-WbPath' {
        $p = Join-Path $env:APPDATA 'Some App\conf.ini'
        Expand-WbPath (ConvertTo-WbTokenPath $p) | Should Be $p
    }
    It 'leaves other paths alone' {
        ConvertTo-WbTokenPath 'Q:\nowhere\file' | Should Be 'Q:\nowhere\file'
    }
}

Describe 'Entries' {
    $src = Join-Path $TestDrive 'src'
    New-TestTree $src

    It 'expands wildcards and Only children' {
        $cfg = Initialize-WbConfig -Config @{ Destination = (Join-Path $TestDrive 'dst'); Items = @(
                @{ Name = 'Prof'; Path = "$src\profiles\*"; Only = @('prefs.js', 'missing.json') }) }
        $e = @(Resolve-WbEntries -Config $cfg)
        $e.Count | Should Be 2
        ($e | ForEach-Object Stored | Sort-Object) -join ';' | Should Be 'Prof\a.default\prefs.js;Prof\b.work\prefs.js'
    }
    It 'reports missing paths' {
        $cfg = Initialize-WbConfig -Config @{ Destination = 'D:\b'; Items = @(@{ Name = 'Nope'; Path = "$src\does-not-exist" }) }
        (Resolve-WbEntries -Config $cfg).Kind | Should Be 'missing'
    }
    It 'filters with -Only' {
        $cfg = Initialize-WbConfig -Config @{ Destination = 'D:\b'; Items = @(@{ Name = 'One'; Path = "$src\app" }, @{ Name = 'Two'; Path = "$src\single.ini" }) }
        @(Resolve-WbEntries -Config $cfg -Only 'Tw*').Count | Should Be 1
    }
}

Describe 'Duplicate detection' {
    $old = Join-Path $TestDrive 'old'
    [void](New-Item -ItemType Directory -Path $old -Force)
    [IO.File]::WriteAllText("$old\settings.json", '{"theme":"dark"}')
    [IO.File]::WriteAllText("$old\renamed.json", '{"theme":"dark"}')
    [IO.File]::WriteAllText("$old\empty.lock", '')

    $index = New-WbDupIndex -Roots @($old) -MaxFileBytes 1MB
    It 'keys on name and content' {
        $f = New-Item -ItemType File -Path "$TestDrive\settings.json" -Value '{"theme":"dark"}' -Force
        $index.ContainsKey((Get-WbDupKey $f)) | Should Be $true
        $g = New-Item -ItemType File -Path "$TestDrive\other.json" -Value '{"theme":"dark"}' -Force
        $index.ContainsKey((Get-WbDupKey $g)) | Should Be $false
    }
    It 'never matches empty files' {
        $e = New-Item -ItemType File -Path "$TestDrive\empty.lock" -Force
        Get-WbDupKey $e | Should BeNullOrEmpty
        $index.Count | Should Be 2
    }
}

Describe 'Backup and restore' {
    $src = Join-Path $TestDrive 'src'
    $dst = Join-Path $TestDrive 'dst'
    New-TestTree $src
    $cfg = Initialize-WbConfig -Config @{
        Destination = $dst; Autostart = $false; AppList = $false
        Items       = @(
            @{ Name = 'App'; Path = "$src\app"; Exclude = @('Cache') }
            @{ Name = 'Prof'; Path = "$src\profiles\*"; Only = @('prefs.js') }
            @{ Name = 'Ini'; Path = "$src\single.ini" }
            @{ Name = 'Gone'; Path = "$src\nothing-here" }
        )
    }

    $ok = Invoke-WbBackup -Config $cfg 6>$null

    It 'succeeds' { $ok | Should Be $true }
    It 'copies folders, minus excluded ones' {
        Join-Path $dst 'App\sub\notes.txt' | Should Exist
        Join-Path $dst 'App\Cache' | Should Not Exist
    }
    It 'copies Only children per wildcard match' {
        Join-Path $dst 'Prof\a.default\prefs.js' | Should Exist
        Join-Path $dst 'Prof\a.default\cache2' | Should Not Exist
        Join-Path $dst 'Prof\b.work\prefs.js' | Should Exist
    }
    It 'writes a manifest with every entry' {
        $m = Get-Content (Join-Path $dst 'manifest.json') -Raw | ConvertFrom-Json
        @($m.entries).Count | Should Be 5
        @($m.entries | Where-Object status -eq 'missing').Count | Should Be 1
    }
    It 'restores deleted files and keeps newer ones' {
        Remove-Item "$src\app" -Recurse -Force
        [IO.File]::WriteAllText("$src\single.ini", '[edited later]')
        (Get-Item "$src\single.ini").LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddHours(1)
        $r = Invoke-WbRestore -BackupPath $dst 6>$null
        $r | Should Be $true
        Get-Content "$src\app\sub\notes.txt" | Should Be 'hello'
        Get-Content "$src\single.ini" | Should Be '[edited later]'
    }
    It 'overwrites newer files with -Force' {
        [void](Invoke-WbRestore -BackupPath $dst -Only 'Ini' -Force 6>$null)
        Get-Content "$src\single.ini" | Should Be '[x]'
    }
    It 'writes nothing on -DryRun' {
        Remove-Item "$src\profiles" -Recurse -Force
        [void](Invoke-WbRestore -BackupPath $dst -DryRun 6>$null)
        "$src\profiles" | Should Not Exist
    }
    It 'skips folders already in older backups and restores them from there' {
        $dst2 = Join-Path $TestDrive 'dst2'
        $cfg2 = Initialize-WbConfig -Config @{
            Destination = $dst2; Autostart = $false; AppList = $false
            Backup_old = @($dst); Items = @(@{ Name = 'App'; Path = "$src\app" })
        }
        [void](Invoke-WbBackup -Config $cfg2 6>$null)
        Join-Path $dst2 'App' | Should Not Exist
        $m = Get-Content (Join-Path $dst2 'manifest.json') -Raw | ConvertFrom-Json
        $m.entries[0].status | Should Be 'dedup'

        Remove-Item "$src\app" -Recurse -Force
        [void](Invoke-WbRestore -BackupPath $dst2 6>$null)
        Get-Content "$src\app\settings.json" | Should Be '{"theme":"dark"}'
        "$src\app\empty.lock" | Should Exist
    }
}

Describe 'Paths for display and input' {
    It 'shows the home folder as ~' {
        Format-WbHomePath (Join-Path $env:USERPROFILE 'Documents') | Should Be '~\Documents'
        Format-WbHomePath 'D:\x' | Should Be 'D:\x'
    }
    It 'accepts any slashes and a trailing slash' {
        ConvertTo-WbCleanPath 'f:/WinBackup010/' | Should Be 'F:\WinBackup010'
        ConvertTo-WbCleanPath 'F:\WinBackup010\' | Should Be 'F:\WinBackup010'
        ConvertTo-WbCleanPath '"D:\Backups"' | Should Be 'D:\Backups'
        ConvertTo-WbCleanPath 'E:\' | Should Be 'E:\'
    }
}

Describe 'Settings edits' {
    $cfgText = @"
@{
    Destination = 'D:\Old'
    Items = @(
        # a note
        @{ Name = 'One'; Path = 'C:\one' }
        # @{ Name = 'Two'; Path = 'C:\two' }
        @{ Name = 'Multi'; Path = 'C:\multi\*'; Only = @(
                'a.js',
                'b.js') }
    )
    Registry = @(
        @{ Name = 'Reg'; Key = 'HKCU\Console' }
    )
}
"@
    $p = Join-Path $TestDrive 'edit.psd1'
    BeforeEach { Set-Content -LiteralPath $p -Value $cfgText -Encoding UTF8 }

    It 'lists items with their state, not registry entries' {
        $items = @(Get-WbConfigItemLines -Path $p)
        ($items | ForEach-Object { "$($_.Name)=$($_.Enabled)" }) -join ',' | Should Be 'One=True,Two=False,Multi=True'
    }
    It 'switches a one-line item off and on' {
        Set-WbConfigItemEnabled -Path $p -Name 'One' -Enabled $false
        @((Import-WbConfig $p).Items).Count | Should Be 1
        Set-WbConfigItemEnabled -Path $p -Name 'One' -Enabled $true
        @((Import-WbConfig $p).Items).Count | Should Be 2
    }
    It 'switches on an item that came commented out' {
        Set-WbConfigItemEnabled -Path $p -Name 'Two' -Enabled $true
        ((Import-WbConfig $p).Items | ForEach-Object Name) -join ',' | Should Be 'One,Two,Multi'
    }
    It 'switches a multi-line item off and back on intact' {
        Set-WbConfigItemEnabled -Path $p -Name 'Multi' -Enabled $false
        ((Import-WbConfig $p).Items | ForEach-Object Name) -join ',' | Should Be 'One'
        Set-WbConfigItemEnabled -Path $p -Name 'Multi' -Enabled $true
        $m = (Import-WbConfig $p).Items | Where-Object { $_.Name -eq 'Multi' }
        $m.Only -join ',' | Should Be 'a.js,b.js'
    }
    It 'changes the destination and keeps comments' {
        Set-WbConfigDestination -Path $p -Destination 'e:/New Backups/' | Should Be 'E:\New Backups'
        (Import-WbConfig $p).Destination | Should Be 'E:\New Backups'
        (Get-Content $p -Raw) -match '# a note' | Should Be $true
    }
}

Describe 'init' {
    It 'writes a config that loads back' {
        $p = Join-Path $TestDrive 'cfg.psd1'
        New-WbConfigFile -Path $p -CatalogPath (Join-Path $repo 'config\catalog.psd1') -Destination 'D:\Backups\Test' | Out-Null
        (Import-WbConfig -Path $p).Destination | Should Be 'D:\Backups\Test'
    }
    It 'refuses to overwrite without -Force' {
        $p = Join-Path $TestDrive 'cfg2.psd1'
        Set-Content $p '@{}'
        { New-WbConfigFile -Path $p -CatalogPath (Join-Path $repo 'config\catalog.psd1') } | Should Throw
    }
}
