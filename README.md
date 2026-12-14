# winbackup

[![CI](https://github.com/KyrRt1n/winbackup/actions/workflows/ci.yml/badge.svg)](https://github.com/KyrRt1n/winbackup/actions/workflows/ci.yml)

[Русский](README.ru.md)

A PowerShell script to run before reinstalling Windows. Copying Documents and Desktop is easy,
the annoying part is everything else - app configs in `%APPDATA%`, the browsers profiles, scripts
that start with Windows, registry keys. Script copies all of that into one folder and
remembers where each thing came from, so it can put it back on the fresh install.

## Usage

```powershell
irm https://raw.githubusercontent.com/KyrRt1n/winbackup/main/install.ps1 | iex
```

This downloads the latest release to `%LOCALAPPDATA%\WinBackup`, checks the SHA256 and opens menu
Or clone the repo and run `.\winbackup.ps1` yourself

On the first run it makes a config from the apps it finds and puts backups on the non-system drive
with the most free space. Change both in the menu under Settings.

```powershell
.\winbackup.ps1 init -Destination D:\Backups\PC   # writes a config with apps it found on this PC
.\winbackup.ps1 plan                              # what will be copied and how big
.\winbackup.ps1 backup
.\winbackup.ps1 backup -Only Zen*, CopyQ
.\winbackup.ps1 restore -DryRun
.\winbackup.ps1 restore
```

Run it again right before wiping the disk: only changed files get copied the second time.

If scripts are blocked: `powershell -ExecutionPolicy Bypass -File .\winbackup.ps1`.

## Config

A `.psd1` file. `init` generates one from [config/catalog.psd1](config/catalog.psd1)
(about 60 apps that i used); [config/example.psd1](config/example.psd1) has comments on every option

```powershell
@{
    Destination = 'D:\Backups\WinBackup'
    Backup_old  = @('D:\Backups')   # don't copy files that are already in an older backup
    GitRoots    = @('%USERPROFILE%\source')

    Items = @(
        @{ Name = 'Documents'; Path = '%USERPROFILE%\Documents' }
        @{ Name = 'source';    Path = '%USERPROFILE%\source'; Exclude = @('node_modules', 'bin', 'obj') }
        @{ Name = 'Firefox';   Path = '%APPDATA%\Mozilla\Firefox\Profiles\*'; Only = @('prefs.js', 'places.sqlite', 'extensions') }
    )
    Registry = @(
        @{ Name = 'Console'; Key = 'HKCU\Console' }
    )
}
```

`Exclude` skips folders by name at any depth, `ExcludeFiles` skips files by mask,
`Only` takes just the listed children (handy for browser profiles).

The config is looked up in `-Config`, then `$env:WINBACKUP_CONFIG`, then `winbackup.local.psd1`
next to the script, then `%USERPROFILE%\.config\winbackup\config.psd1`.

## What else it does

Besides the items in the config, a backup also:

- copies the startup folders, plus any scripts launched from Run keys, startup shortcuts or scheduled tasks
- exports non-Microsoft scheduled tasks to XML
- saves the list of installed programs, plus `winget.json` so `winget import` can reinstall them
- warns about git repos with uncommitted or unpushed changes
- can run `pg_dumpall` if you use PostgreSQL (asks for the password)

Restore never deletes anything and doesn't overwrite files that are newer on disk unless you pass `-Force`.
It prints the `reg import` and `schtasks` commands instead of running them (`-ImportRegistry` if you want it to).

The backup itself is a plain folder, one subfolder per item plus `_autostart`, `_registry`, `_tasks`,
`_meta` and a `manifest.json`, so you can also just grab files from it by hand.

## Caveats

- Close apps before backing up, some lock their files. Whatever failed is listed at the end; run it again after closing the app.
- The catalog leaves out login tokens it knows about (Claude Code, Codex, Gemini, GitHub CLI), but SSH and GPG keys are copied if you keep those items. Keep the backup drive to yourself.
- Only folders under 50 MB are compared against older backups. Bigger ones are always copied, with robocopy.

## Tests

```powershell
Invoke-Pester -Script tests
```

Works with the Pester 3.4 that ships with Windows. CI runs them on Windows PowerShell 5.1.

If an app you use is missing from the catalog, open an issue or a PR.

MIT license.
