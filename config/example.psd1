# Example WinBackup config. Copy it to winbackup.local.psd1 (next to winbackup.ps1) or to
# %USERPROFILE%\.config\winbackup\config.psd1, or let `winbackup init` write one for you.
#
# Paths may use environment variables: %USERPROFILE%, %APPDATA%, %LOCALAPPDATA%, %ProgramData%, ...
@{
    # Where backups go. Use another drive than C:, so a reinstall cannot wipe it.
    Destination = 'D:\Backups\WinBackup'

    # Optional: folders holding older backups. A file that is already there (same name AND same
    # content) is not copied again; a folder is skipped only when all of its files are there.
    # Only files up to SmallDirLimitMB are compared.
    Backup_old         = @('D:\Backups')
    Backup_old_exclude = @('D:\Backups\Old-full-copy')
    SmallDirLimitMB    = 50    # folders up to this size are copied file by file, bigger ones by robocopy

    # Report repositories with uncommitted or unpushed work before backing up.
    GitRoots = @('%USERPROFILE%\source')

    Autostart  = $true          # startup folders, Run keys, scheduled tasks, and the scripts they start
    AppList    = $true          # installed_apps.csv, store_apps.csv, winget.json in _meta
    PostgreSQL = @{ Enabled = $false; User = 'postgres'; Host = 'localhost' }   # pg_dumpall, asks for a password

    Items = @(
        # A whole folder. Exclude = folder names skipped at any depth, ExcludeFiles = file patterns.
        @{ Name = 'Documents'; Path = '%USERPROFILE%\Documents'; Exclude = @('My Music', 'My Pictures', 'My Videos'); ExcludeFiles = @('desktop.ini') }

        # Code without build output.
        @{ Name = 'source'; Path = '%USERPROFILE%\source'; Exclude = @('node_modules', 'bin', 'obj', '.vs', 'target') }

        # A single file.
        @{ Name = 'gitconfig'; Path = '%USERPROFILE%\.gitconfig' }

        # A wildcard matches several folders; Only takes just these children from each one.
        @{ Name = 'FirefoxProfiles'; Path = '%APPDATA%\Mozilla\Firefox\Profiles\*'; Only = @('prefs.js', 'places.sqlite', 'extensions', 'chrome') }
    )

    # Registry keys saved as .reg files.
    Registry = @(
        @{ Name = 'Console'; Key = 'HKCU\Console' }
    )
}
