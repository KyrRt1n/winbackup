# Known locations of things worth saving. `winbackup init` writes every entry whose Path exists
# on the PC into the new config. Optional = $true entries are written commented out.
# Item keys: Name, Path, Only (child names to take), Exclude (folder names to skip),
#            ExcludeFiles (file patterns to skip), Note, Optional.
@{
    Groups = @(
        @{
            Title = 'User folders'
            Items = @(
                @{ Name = 'Desktop'; Path = '%USERPROFILE%\Desktop'; ExcludeFiles = @('desktop.ini') }
                @{ Name = 'Documents'; Path = '%USERPROFILE%\Documents'; Exclude = @('My Music', 'My Pictures', 'My Videos'); ExcludeFiles = @('desktop.ini') }
                @{ Name = 'Pictures'; Path = '%USERPROFILE%\Pictures'; ExcludeFiles = @('desktop.ini') }
                @{ Name = 'Downloads'; Path = '%USERPROFILE%\Downloads'; ExcludeFiles = @('desktop.ini'); Optional = $true; Note = 'Often large and full of installers.' }
                @{ Name = 'Music'; Path = '%USERPROFILE%\Music'; ExcludeFiles = @('desktop.ini'); Optional = $true }
                @{ Name = 'Videos'; Path = '%USERPROFILE%\Videos'; ExcludeFiles = @('desktop.ini'); Optional = $true }
                @{ Name = 'SavedGames'; Path = '%USERPROFILE%\Saved Games'; ExcludeFiles = @('desktop.ini') }
                @{ Name = 'Fonts'; Path = '%LOCALAPPDATA%\Microsoft\Windows\Fonts'; Note = 'Fonts installed for this user only.' }
                @{ Name = 'Hosts'; Path = '%SystemRoot%\System32\drivers\etc\hosts' }
            )
        }
        @{
            Title = 'Code'
            Items = @(
                @{ Name = 'source'; Path = '%USERPROFILE%\source'; Exclude = @('node_modules', '.vs', 'bin', 'obj', '.gradle', 'target', '__pycache__', '.venv') }
                @{ Name = 'IdeaProjects'; Path = '%USERPROFILE%\IdeaProjects'; Exclude = @('node_modules', '.gradle', 'target', 'build', 'out') }
                @{ Name = 'WebstormProjects'; Path = '%USERPROFILE%\WebstormProjects'; Exclude = @('node_modules', 'dist', '.next') }
                @{ Name = 'PycharmProjects'; Path = '%USERPROFILE%\PycharmProjects'; Exclude = @('.venv', 'venv', '__pycache__') }
                @{ Name = 'repos'; Path = '%USERPROFILE%\repos'; Exclude = @('node_modules', '.vs', 'bin', 'obj', 'target', '.venv') }
            )
        }
        @{
            Title = 'Developer tools'
            Items = @(
                @{ Name = 'ssh'; Path = '%USERPROFILE%\.ssh'; Note = 'Private keys: keep the backup drive safe.' }
                @{ Name = 'gnupg'; Path = '%APPDATA%\gnupg' }
                @{ Name = 'gnupg-home'; Path = '%USERPROFILE%\.gnupg'; Note = 'Git Bash keeps GPG keys here.' }
                @{ Name = 'gitconfig'; Path = '%USERPROFILE%\.gitconfig' }
                @{ Name = 'dotconfig'; Path = '%USERPROFILE%\.config' }
                @{ Name = 'PowerShellProfile'; Path = '%USERPROFILE%\Documents\WindowsPowerShell'; Optional = $true; Note = 'Already inside Documents.' }
                @{ Name = 'WindowsTerminal'; Path = '%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'; ExcludeFiles = @('*.log') }
                @{ Name = 'VSCode'; Path = '%APPDATA%\Code\User'; Only = @('settings.json', 'keybindings.json', 'snippets', 'tasks.json') }
                @{ Name = 'VSCodeExtensions'; Path = '%USERPROFILE%\.vscode\extensions\extensions.json' }
                @{ Name = 'Cursor'; Path = '%APPDATA%\Cursor\User'; Only = @('settings.json', 'keybindings.json', 'snippets') }
                @{ Name = 'JetBrains'; Path = '%APPDATA%\JetBrains'; Exclude = @('plugins', 'log', 'jcef_cache', 'tasks', 'eval') }
                @{ Name = 'ClaudeCode'; Path = '%USERPROFILE%\.claude'; Exclude = @('cache', 'downloads', 'shell-snapshots', 'statsig'); ExcludeFiles = @('.credentials.json'); Note = 'Chats, memory and settings. The login token is left out.' }
                @{ Name = 'ClaudeCodeState'; Path = '%USERPROFILE%\.claude.json' }
                @{ Name = 'ClaudeDesktop'; Path = '%APPDATA%\Claude'; Exclude = @('Cache', 'Code Cache', 'GPUCache', 'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache', 'Crashpad', 'blob_storage', 'Service Worker', 'Network', 'vm_bundles', 'logs') }
                @{ Name = 'Codex'; Path = '%USERPROFILE%\.codex'; ExcludeFiles = @('auth.json') }
                @{ Name = 'Gemini'; Path = '%USERPROFILE%\.gemini'; ExcludeFiles = @('oauth_creds.json') }
                @{ Name = 'GitHubCLI'; Path = '%APPDATA%\GitHub CLI'; ExcludeFiles = @('hosts.yml') }
                @{ Name = 'pgAdmin'; Path = '%APPDATA%\pgadmin4'; Exclude = @('sessions', 'logs') }
                @{ Name = 'DBeaver'; Path = '%APPDATA%\DBeaverData\workspace6'; Exclude = @('.metadata') }
                @{ Name = 'Docker'; Path = '%USERPROFILE%\.docker'; Only = @('config.json', 'daemon.json'); Optional = $true }
            )
        }
        @{
            Title = 'Browsers (profile settings, bookmarks, sessions; not caches)'
            Items = @(
                @{ Name = 'ZenProfiles'; Path = '%APPDATA%\zen\Profiles\*'; Only = @('prefs.js', 'user.js', 'containers.json', 'handlers.json', 'search.json.mozlz4', 'xulstore.json', 'extensions.json', 'extension-settings.json', 'extension-preferences.json', 'places.sqlite', 'places.sqlite-wal', 'favicons.sqlite', 'favicons.sqlite-wal', 'permissions.sqlite', 'content-prefs.sqlite', 'storage-sync-v2.sqlite', 'storage-sync-v2.sqlite-wal', 'zen-sessions.jsonlz4', 'zen-themes.json', 'zen-keyboard-shortcuts.json', 'chrome', 'extensions', 'browser-extension-data', 'bookmarkbackups', 'sessionstore-backups', 'zen-sessions-backup') }
                @{ Name = 'ZenProfileList'; Path = '%APPDATA%\zen\profiles.ini' }
                @{ Name = 'FirefoxProfiles'; Path = '%APPDATA%\Mozilla\Firefox\Profiles\*'; Only = @('prefs.js', 'user.js', 'containers.json', 'handlers.json', 'search.json.mozlz4', 'xulstore.json', 'extensions.json', 'places.sqlite', 'favicons.sqlite', 'permissions.sqlite', 'chrome', 'extensions', 'browser-extension-data', 'bookmarkbackups', 'sessionstore-backups') }
                @{ Name = 'FirefoxProfileList'; Path = '%APPDATA%\Mozilla\Firefox\profiles.ini' }
                @{ Name = 'ChromeBookmarks'; Path = '%LOCALAPPDATA%\Google\Chrome\User Data\*\Bookmarks'; Note = 'Chrome syncs most things to your Google account; this is a fallback.' }
                @{ Name = 'EdgeBookmarks'; Path = '%LOCALAPPDATA%\Microsoft\Edge\User Data\*\Bookmarks'; Optional = $true }
                @{ Name = 'BraveBookmarks'; Path = '%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data\*\Bookmarks' }
            )
        }
        @{
            Title = 'Apps'
            Items = @(
                @{ Name = 'NotepadPlusPlus'; Path = '%APPDATA%\Notepad++'; Exclude = @('backup', 'plugins') }
                @{ Name = 'Everything'; Path = '%APPDATA%\Everything\Everything.ini' }
                @{ Name = 'CopyQ'; Path = '%APPDATA%\copyq'; Note = 'Clipboard history and settings.' }
                @{ Name = 'ShareX'; Path = '%USERPROFILE%\Documents\ShareX'; Only = @('ApplicationConfig.json', 'HotkeysConfig.json', 'UploadersConfig.json'); Optional = $true; Note = 'Already inside Documents.' }
                @{ Name = 'qBittorrent'; Path = '%APPDATA%\qBittorrent' }
                @{ Name = 'qBittorrentTorrents'; Path = '%LOCALAPPDATA%\qBittorrent\BT_backup'; Optional = $true; Note = 'Active torrent list.' }
                @{ Name = 'RustDesk'; Path = '%APPDATA%\RustDesk\config' }
                @{ Name = 'SmoothScroll'; Path = '%APPDATA%\SmoothScroll' }
                @{ Name = 'BetterDiscord'; Path = '%APPDATA%\BetterDiscord'; Only = @('plugins', 'themes', 'data') }
                @{ Name = 'Vesktop'; Path = '%APPDATA%\vesktop'; Only = @('settings.json', 'settings', 'themes') }
                @{ Name = 'Vencord'; Path = '%APPDATA%\Vencord'; Only = @('settings', 'themes') }
                @{ Name = 'Raycast'; Path = '%USERPROFILE%\.Raycast.backups' }
                @{ Name = 'Start11'; Path = '%LOCALAPPDATA%\Stardock\Start11' }
                @{ Name = 'Start11Shared'; Path = '%ProgramData%\Stardock\Start11' }
                @{ Name = 'SteelSeriesGG'; Path = '%ProgramData%\SteelSeries\GG'; Only = @('apps', 'db'); Optional = $true }
                @{ Name = 'NilesoftShell'; Path = '%ProgramFiles%\Nilesoft Shell'; Only = @('shell.nss', 'imports') }
                @{ Name = 'PowerToys'; Path = '%LOCALAPPDATA%\Microsoft\PowerToys'; Exclude = @('Logs', 'Updates'); Optional = $true; Note = 'PowerToys can also write its own backup: Settings > General > Backup.' }
                @{ Name = 'AutoHotkey'; Path = '%USERPROFILE%\Documents\AutoHotkey'; Optional = $true; Note = 'Already inside Documents.' }
                @{ Name = 'OBS'; Path = '%APPDATA%\obs-studio'; Exclude = @('logs', 'crashes', 'profiler_data', 'updates', 'plugin_config\obs-browser') }
                @{ Name = 'mpv'; Path = '%APPDATA%\mpv' }
                @{ Name = 'Telegram'; Path = '%APPDATA%\Telegram Desktop\tdata'; Only = @('settingss', 'shortcuts-custom.json'); Optional = $true; Note = 'Chats live in the cloud; this keeps only local settings.' }
                @{ Name = 'Obsidian'; Path = '%APPDATA%\obsidian\obsidian.json' }
                @{ Name = 'KeePassXC'; Path = '%APPDATA%\KeePassXC' }
                @{ Name = 'Flow'; Path = '%APPDATA%\FlowLauncher\Settings' }
                @{ Name = 'MSI Afterburner'; Path = '%ProgramFiles(x86)%\MSI Afterburner\Profiles' }
                @{ Name = 'Rainmeter'; Path = '%APPDATA%\Rainmeter' }
            )
        }
        @{
            Title = 'Games'
            Items = @(
                @{ Name = 'LocalLow'; Path = '%USERPROFILE%\AppData\LocalLow'; Exclude = @('Microsoft', 'AMD', 'Intel', 'NVIDIA', 'Temp', 'Sun', 'Adobe', 'Mozilla'); Note = 'Unity games keep saves here.' }
                @{ Name = 'SteamUserdata'; Path = '%ProgramFiles(x86)%\Steam\userdata'; Optional = $true; Note = 'Per-game configs; most saves are in Steam Cloud.' }
                @{ Name = 'MinecraftSaves'; Path = '%APPDATA%\.minecraft'; Only = @('saves', 'options.txt', 'screenshots', 'resourcepacks') }
            )
        }
    )

    Registry = @(
        @{ Name = 'SmoothScroll'; Key = 'HKCU\Software\SmoothScroll' }
        @{ Name = 'Stardock'; Key = 'HKCU\Software\Stardock' }
        @{ Name = 'ConsoleSettings'; Key = 'HKCU\Console' }
        @{ Name = 'Explorer-Advanced'; Key = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' }
        @{ Name = 'PuTTY'; Key = 'HKCU\Software\SimonTatham\PuTTY' }
        @{ Name = 'WinSCP'; Key = 'HKCU\Software\Martin Prikryl\WinSCP 2' }
        @{ Name = 'Mouse'; Key = 'HKCU\Control Panel\Mouse' }
        @{ Name = 'Keyboard'; Key = 'HKCU\Control Panel\Keyboard' }
    )
}


