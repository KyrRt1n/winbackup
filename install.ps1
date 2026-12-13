# WinBackup bootstrapper. Run it with:
#
#   irm https://raw.githubusercontent.com/KyrRt1n/winbackup/main/install.ps1 | iex
#
# It downloads the latest release (or main if there is none), checks the SHA256 published
# with the release, unpacks it to %LOCALAPPDATA%\WinBackup and opens the menu.
# Nothing is installed system-wide; delete that folder to remove it.

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $repo = 'KyrRt1n/winbackup'
    $home_ = Join-Path $env:LOCALAPPDATA 'WinBackup'
    $tmp = Join-Path $env:TEMP ("winbackup-" + [guid]::NewGuid().ToString('N'))

    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
        Write-Host 'PowerShell is in restricted language mode here; WinBackup cannot run.' -ForegroundColor Red
        return
    }

    try {
        [void](New-Item -ItemType Directory -Path $tmp)
        $zip = Join-Path $tmp 'winbackup.zip'
        $hash = $null
        try {
            $rel = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'winbackup-installer' }
            $asset = $rel.assets | Where-Object { $_.name -like 'winbackup-*.zip' } | Select-Object -First 1
            $sum = $rel.assets | Where-Object { $_.name -eq "$($asset.name).sha256" } | Select-Object -First 1
            if (-not $asset) { throw 'no zip asset' }
            Write-Host "Downloading WinBackup $($rel.tag_name)..." -ForegroundColor Cyan
            Invoke-WebRequest $asset.browser_download_url -OutFile $zip -UseBasicParsing
            if ($sum) { $hash = ((Invoke-RestMethod $sum.browser_download_url) -split '\s+')[0].Trim() }
        } catch {
            Write-Host 'No release found, downloading the main branch...' -ForegroundColor Cyan
            Invoke-WebRequest "https://github.com/$repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
        }

        if ($hash) {
            $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            if ($actual -ne $hash) { throw "SHA256 mismatch: expected $hash, got $actual. Download aborted." }
            Write-Host 'SHA256 verified.' -ForegroundColor Green
        }

        Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
        $src = Get-ChildItem -LiteralPath $tmp -Recurse -Filter winbackup.ps1 | Select-Object -First 1
        if (-not $src) { throw 'winbackup.ps1 not found in the download.' }

        # keep the user's own config when updating
        [void](New-Item -ItemType Directory -Path $home_ -Force)
        foreach ($d in 'src', 'config') { Remove-Item -LiteralPath (Join-Path $home_ $d) -Recurse -Force -ErrorAction SilentlyContinue }
        Copy-Item -Path (Join-Path $src.DirectoryName '*') -Destination $home_ -Recurse -Force
        Get-ChildItem -LiteralPath $home_ -Recurse -File | Unblock-File
        Write-Host "Installed to $home_" -ForegroundColor Green
        Write-Host "Next time run:  powershell -ExecutionPolicy Bypass -File `"$home_\winbackup.ps1`"" -ForegroundColor DarkGray
    } catch {
        Write-Host $_.Exception.Message -ForegroundColor Red
        return
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $home_ 'winbackup.ps1')
}
