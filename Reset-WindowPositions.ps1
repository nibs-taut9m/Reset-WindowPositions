#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Resets saved window positions and sizes for Windows native components and major desktop applications.
.DESCRIPTION
    Cleans Win32 ShellBags, UWP / WinUI 3 sandbox registry hives, multi-monitor topology caches,
    and window coordinates for Chromium browsers, VS Code, Windows Terminal, Electron apps, and qBittorrent.
.PARAMETER Force
    Skips the interactive confirmation prompt and immediately terminates target processes to begin cleanup.
.PARAMETER SkipThirdParty
    Resets only native Windows components and UWP apps, skipping third-party desktop software (browsers, VS Code, etc.).
.PARAMETER OnlyUWP
    Resets only UWP / WinUI 3 applications (e.g., Microsoft Store, modern File Explorer).
.EXAMPLE
    .\Reset-WindowPositions.ps1
.EXAMPLE
    .\Reset-WindowPositions.ps1 -Force -SkipThirdParty
#>

[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$SkipThirdParty,
    [switch]$OnlyUWP
)

if (-not $Force) {
    Write-Warning "This operation will forcefully close File Explorer, browsers, VS Code, and qBittorrent. Please save all unsaved work first."
    $confirm = Read-Host "Do you want to continue? (Y/N)"
    if ($confirm -notmatch '^[Yy]$') {
        Write-Host "Operation cancelled." -ForegroundColor Gray
        exit 0
    }
}

# Helper function: Create a .bak backup and write content in UTF-8 without BOM
function Save-Utf8NoBomWithBackup {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$Content
    )
    try {
        Copy-Item -Path $FilePath -Destination "$FilePath.bak" -Force -ErrorAction SilentlyContinue
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($FilePath, $Content, $utf8NoBom)
    }
    catch {
        Write-Warning "Failed to write configuration file: $FilePath ($($_.Exception.Message))"
    }
}

Write-Host "=== Starting Global Window Position & Size Reset ===" -ForegroundColor Cyan

# ---------------------------------------------------------
# Part 1: Terminate target processes to prevent in-memory coordinates from overwriting disk
# ---------------------------------------------------------
Write-Host "[1/6] Terminating target applications and desktop shell processes..." -ForegroundColor Yellow

$targetProcesses = @("WinStore.App", "ApplicationFrameHost", "explorer")
if (-not $OnlyUWP -and -not $SkipThirdParty) {
    $targetProcesses += @(
        "msedge", "chrome", "brave", "vivaldi", "opera",
        "Code", "qbittorrent"
    )
}

foreach ($proc in $targetProcesses) {
    Stop-Process -Name $proc -Force -ErrorAction SilentlyContinue
}
if (-not $OnlyUWP -and -not $SkipThirdParty) {
    taskkill /f /im msedge.exe 2>$null | Out-Null
}
Start-Sleep -Seconds 1

# ---------------------------------------------------------
# Part 2: Reset Win32 legacy windows, File Explorer, and ShellBags layouts
# ---------------------------------------------------------
if (-not $OnlyUWP) {
    Write-Host "[2/6] Cleaning File Explorer, ShellBags, and legacy Win32 window streams..." -ForegroundColor Yellow

    $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    "TaskbarRestoredPlacement", "WindowPlacement", "FolderViewOptions" | ForEach-Object {
        Remove-ItemProperty -Path $advPath -Name $_ -ErrorAction SilentlyContinue
    }

    Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams\Desktop" -Name "TaskbarWinXp" -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\Shell\Bags\1\Desktop" -Name "FFlags" -ErrorAction SilentlyContinue

    $shellPaths = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams\Defaults",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StreamMRU",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\WindowPosition",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband\AuxilliaryPins",
        "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU",
        "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags",
        "HKCU:\Software\Microsoft\Windows\Shell\BagMRU",
        "HKCU:\Software\Microsoft\Windows\Shell\Bags"
    )
    foreach ($p in $shellPaths) {
        if (Test-Path $p) {
            Remove-Item -Path $p -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
else {
    Write-Host "[2/6] Skipped Win32 and ShellBags cleanup (-OnlyUWP)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------
# Part 3: Reset UWP / WinUI 3 modern apps (Microsoft Store, modern File Explorer, etc.)
# ---------------------------------------------------------
Write-Host "[3/6] Cleaning UWP / WinUI 3 sandbox hives and system session view caches..." -ForegroundColor Yellow

# 1. Mount and erase window coordinate keys inside UWP settings.dat (preserves account sign-in state)
Get-ChildItem "$env:LocalAppData\Packages\*\Settings\settings.dat" -ErrorAction SilentlyContinue | ForEach-Object {
    $hiveLoaded = $false
    try {
        reg load "HKU\TempUwpHive" $_.FullName 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $hiveLoaded = $true
            reg delete "HKU\TempUwpHive\LocalState\ApplicationView" /f 2>$null | Out-Null
            reg delete "HKU\TempUwpHive\SystemAppData\Helium" /f 2>$null | Out-Null
        }
    }
    finally {
        if ($hiveLoaded) {
            [gc]::Collect()
            [gc]::WaitForPendingFinalizers()
            Start-Sleep -Milliseconds 100
            reg unload "HKU\TempUwpHive" 2>$null | Out-Null
        }
    }
}

# 2. Clean system-level CoreWindow / ApplicationViewManagement session boundary caches
Get-ChildItem "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\SessionInfo" -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item -Path "$($_.PSPath)\ApplicationViewManagement" -Recurse -Force -ErrorAction SilentlyContinue
}

# 3. Clean AppModel system view dimension records
$sysAppDataRoot = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData"
if (Test-Path $sysAppDataRoot) {
    Get-ChildItem -Path $sysAppDataRoot -Recurse -ErrorAction SilentlyContinue | Where-Object {
        $_.PSChildName -match "PersistedPickerData|PSR"
    } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. Clean Windows Terminal initialPosition setting (preserves profiles and color schemes)
$wtSettings = "$env:LocalAppData\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
if (Test-Path $wtSettings) {
    try {
        $wtJson = Get-Content $wtSettings -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($wtJson.PSObject.Properties['initialPosition']) {
            $wtJson.PSObject.Properties.Remove('initialPosition')
            $newContent = $wtJson | ConvertTo-Json -Depth 100
            Save-Utf8NoBomWithBackup -FilePath $wtSettings -Content $newContent
        }
    }
    catch {
        Write-Warning "Skipped parsing Windows Terminal settings: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------
# Part 4: Clean multi-monitor topology and global DPI scaling position memory
# ---------------------------------------------------------
if (-not $OnlyUWP) {
    Write-Host "[4/6] Resetting multi-monitor connectivity and DPI scaling position memory..." -ForegroundColor Yellow

    $gfxPaths = @(
        "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration\*",
        "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Connectivity\*",
        "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\ScaleFactors\*"
    )
    foreach ($gp in $gfxPaths) {
        Remove-Item -Path $gp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
else {
    Write-Host "[4/6] Skipped multi-monitor topology cache cleanup (-OnlyUWP)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------
# Part 5: Clean major third-party desktop app window coordinates (preserves user data & settings)
# ---------------------------------------------------------
if (-not $OnlyUWP -and -not $SkipThirdParty) {
    Write-Host "[5/6] Cleaning window coordinates for browsers, VS Code, Electron apps, and qBittorrent..." -ForegroundColor Yellow

    # 1. Chromium-based browsers (Edge, Chrome, Brave, Vivaldi)
    $browserUserDirs = @(
        "$env:LocalAppData\Microsoft\Edge\User Data",
        "$env:LocalAppData\Google\Chrome\User Data",
        "$env:LocalAppData\BraveSoftware\Brave-Browser\User Data",
        "$env:LocalAppData\Vivaldi\User Data"
    )
    foreach ($base in $browserUserDirs) {
        if (Test-Path $base) {
            Get-ChildItem -Path $base -Filter "Preferences" -Recurse -Depth 2 -ErrorAction SilentlyContinue | ForEach-Object {
                try {
                    $json = Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($json.browser -and $json.browser.PSObject.Properties['window_placement']) {
                        $json.browser.PSObject.Properties.Remove('window_placement')
                        $newContent = $json | ConvertTo-Json -Depth 100 -Compress
                        Save-Utf8NoBomWithBackup -FilePath $_.FullName -Content $newContent
                    }
                }
                catch {
                    Write-Warning "Failed to process browser preferences: $($_.FullName)"
                }
            }
        }
    }

    # 2. VS Code window state
    $vscodeStorage = "$env:AppData\Code\User\globalStorage\storage.json"
    if (Test-Path $vscodeStorage) {
        try {
            $vsJson = Get-Content $vscodeStorage -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($vsJson.PSObject.Properties['windowsState']) {
                $vsJson.PSObject.Properties.Remove('windowsState')
                $newContent = $vsJson | ConvertTo-Json -Depth 100
                Save-Utf8NoBomWithBackup -FilePath $vscodeStorage -Content $newContent
            }
        }
        catch {
            Write-Warning "Failed to process VS Code storage: $vscodeStorage"
        }
    }

    # 3. Generic Electron app window state files
    $electronStateFiles = @("window-state.json", "bounds-info.json", "window-state-main.json", ".window-state.json")
    Get-ChildItem -Path $env:AppData, $env:LocalAppData -Include $electronStateFiles -Recurse -Depth 3 -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
    }

    # 4. qBittorrent window geometry
    $qbIni = "$env:AppData\qBittorrent\qBittorrent.ini"
    if (Test-Path $qbIni) {
        try {
            $filteredLines = (Get-Content $qbIni -Encoding UTF8) -notmatch '^.*Geometry=.*$'
            Save-Utf8NoBomWithBackup -FilePath $qbIni -Content ($filteredLines -join "`r`n")
        }
        catch {
            Write-Warning "Failed to process qBittorrent config: $qbIni"
        }
    }
}
else {
    Write-Host "[5/6] Skipped third-party desktop app cleanup" -ForegroundColor DarkGray
}

# ---------------------------------------------------------
# Part 6: Restart desktop environment
# ---------------------------------------------------------
Write-Host "[6/6] Restarting File Explorer..." -ForegroundColor Yellow
Start-Process explorer.exe

Write-Host "=== Window position reset complete! Signing out or rebooting is recommended to clear DWM memory cache ===" -ForegroundColor Green
