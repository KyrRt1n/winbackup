# winbackup

[English](README.md)

Скрипт на PowerShell, который запускают перед переустановкой Windows. Скопировать Документы
и Рабочий стол несложно, неудобно со всем остальным: конфиги программ в `%APPDATA%`,
профили браузеров, скрипты из автозагрузки, ключи реестра. Скрипт собирает это в одну
папку и запоминает, откуда что взял, чтобы потом разложить обратно на чистой системе.

## Как пользоваться

```powershell
irm https://raw.githubusercontent.com/KyrRt1n/winbackup/main/install.ps1 | iex
```

Скачает последний релиз в `%LOCALAPPDATA%\WinBackup`, проверит SHA256 и откроет меню.
Можно и просто склонировать репо и запустить `.\winbackup.ps1`.

При первом запуске он сам создаёт конфиг из найденных программ и кладёт бэкапы на несистемный
диск, где больше всего свободного места. И то и другое меняется в меню, в Settings.

```powershell
.\winbackup.ps1 init -Destination D:\Backups\PC   # создаст конфиг из программ, найденных на ПК
.\winbackup.ps1 plan                              # что будет скопировано и сколько это весит
.\winbackup.ps1 backup
.\winbackup.ps1 backup -Only Zen*, CopyQ
.\winbackup.ps1 restore -DryRun
.\winbackup.ps1 restore
```

Перед самым форматированием можно прогнать ещё раз: второй раз копируются только изменения.

Если запуск скриптов запрещён: `powershell -ExecutionPolicy Bypass -File .\winbackup.ps1`.

## Конфиг

Обычный `.psd1`. `init` собирает его по [config/catalog.psd1](config/catalog.psd1)
(около 60 программ, которыми я пользовался), а в [config/example.psd1](config/example.psd1)
расписаны все параметры.

```powershell
@{
    Destination = 'D:\Backups\WinBackup'
    Backup_old  = @('D:\Backups')   # не копировать то, что уже лежит в старом бэкапе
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

`Exclude` пропускает папки с таким именем на любой глубине, `ExcludeFiles` пропускает файлы по маске,
`Only` берёт из папки только перечисленное (удобно для профилей браузеров).

Конфиг ищется так: `-Config`, потом `$env:WINBACKUP_CONFIG`, потом `winbackup.local.psd1` рядом
со скриптом, потом `%USERPROFILE%\.config\winbackup\config.psd1`.

## Что ещё он делает

Кроме пунктов из конфига, бэкап ещё:

- копирует папки автозагрузки и скрипты, на которые ссылаются ключи Run, ярлыки и задачи планировщика
- выгружает в XML задачи планировщика, кроме майкрософтовских
- сохраняет список установленных программ и `winget.json`, чтобы потом поставить всё через `winget import`
- предупреждает про git-репозитории с незакоммиченными или незапушенными изменениями
- может сделать `pg_dumpall`, если у тебя PostgreSQL (спросит пароль)

Восстановление ничего не удаляет и не трогает файлы, которые на диске новее, если не указать `-Force`.
Команды `reg import` и `schtasks` оно выводит, а не выполняет (с `-ImportRegistry` выполнит импорт реестра).

Сам бэкап это обычная папка: по подпапке на каждый пункт, плюс `_autostart`, `_registry`, `_tasks`,
`_meta` и `manifest.json`. Так что файлы оттуда можно доставать и руками.

## Нюансы

- Перед бэкапом закрой программы, некоторые держат свои файлы. Что не скопировалось, будет в конце списка; закрой программу и запусти ещё раз.
- Известные каталогу токены входа (Claude Code, Codex, Gemini, GitHub CLI) не сохраняются, а вот SSH и GPG ключи копируются, если эти пункты есть в конфиге. Диск с бэкапом никому не давай.
- Со старыми бэкапами сравниваются только папки до 50 МБ. Большие копируются всегда, через robocopy.

## Тесты

```powershell
Invoke-Pester -Script tests
```

Работают на Pester 3.4, который идёт с Windows. CI гоняет их на Windows PowerShell 5.1.

Если в каталоге нет программы, которой ты пользуешься, открывай issue или PR.

Лицензия MIT.
