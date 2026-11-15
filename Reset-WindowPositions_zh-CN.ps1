#Requires -RunAsAdministrator
<#
.SYNOPSIS
    重置 Windows 全局及主流桌面应用的窗口位置与尺寸记忆。
.DESCRIPTION
    清理 Win32 ShellBags、UWP / WinUI 3 沙盒配置单元、多显示器拓扑缓存，
    以及 Chromium 浏览器、VS Code、Windows Terminal、Electron 应用与 qBittorrent 的窗口坐标。
.PARAMETER Force
    跳过执行前的交互确认提示，直接终止相关进程并清理。
.PARAMETER SkipThirdParty
    仅清理系统原生窗口与 UWP 应用，跳过浏览器、VS Code 等第三方桌面软件。
.PARAMETER OnlyUWP
    仅清理 UWP / WinUI 3 应用（如 Microsoft Store、新版资源管理器等）的窗口缓存。
.EXAMPLE
    .\Reset-WindowPositions_zh-CN.ps1
.EXAMPLE
    .\Reset-WindowPositions_zh-CN.ps1 -Force -SkipThirdParty
#>

[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$SkipThirdParty,
    [switch]$OnlyUWP
)

if (-not $Force) {
    Write-Warning "此操作将强制关闭资源管理器、浏览器、VS Code 及 qBittorrent，请确保已保存所有未保存的工作。"
    $confirm = Read-Host "是否继续执行？(Y/N)"
    if ($confirm -notmatch '^[Yy]$') {
        Write-Host "已取消操作。" -ForegroundColor Gray
        exit 0
    }
}

# 辅助函数：创建 .bak 备份并以无 BOM 的纯 UTF-8 编码写入文件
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
        Write-Warning "写入配置文件失败: $FilePath ($($_.Exception.Message))"
    }
}

Write-Host "=== 开始执行全局窗口位置与尺寸重置 ===" -ForegroundColor Cyan

# ---------------------------------------------------------
# 第一部分：终止进程，阻断内存中的旧窗口坐标回写
# ---------------------------------------------------------
Write-Host "[1/6] 正在终止相关应用与桌面宿主进程..." -ForegroundColor Yellow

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
# 第二部分：重置 Win32 传统窗口、资源管理器与 ShellBags 布局
# ---------------------------------------------------------
if (-not $OnlyUWP) {
    Write-Host "[2/6] 正在清理资源管理器、ShellBags 与传统窗口位置流..." -ForegroundColor Yellow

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
    Write-Host "[2/6] 已跳过 Win32 与 ShellBags 清理 (-OnlyUWP)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------
# 第三部分：重置 UWP / WinUI 3 现代应用（含商店、新版资源管理器等）
# ---------------------------------------------------------
Write-Host "[3/6] 正在清理 UWP / WinUI 3 沙盒配置单元与系统会话窗口缓存..." -ForegroundColor Yellow

# 1. 挂载并精准擦除所有 UWP 应用沙盒 settings.dat 中的窗口坐标键（保留账号登录状态）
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

# 2. 清理系统级 CoreWindow / ApplicationViewManagement 会话边界缓存
Get-ChildItem "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\SessionInfo" -ErrorAction SilentlyContinue | ForEach-Object {
    Remove-Item -Path "$($_.PSPath)\ApplicationViewManagement" -Recurse -Force -ErrorAction SilentlyContinue
}

# 3. 清理系统应用模型中的视图尺寸记录
$sysAppDataRoot = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData"
if (Test-Path $sysAppDataRoot) {
    Get-ChildItem -Path $sysAppDataRoot -Recurse -ErrorAction SilentlyContinue | Where-Object {
        $_.PSChildName -match "PersistedPickerData|PSR"
    } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

# 4. 清理 Windows Terminal 初始坐标配置（保留配色与配置文件）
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
        Write-Warning "解析 Windows Terminal 配置时跳过: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------
# 第四部分：清理多显示器拓扑与全局缩放位置记忆
# ---------------------------------------------------------
if (-not $OnlyUWP) {
    Write-Host "[4/6] 正在重置多显示器连接与分辨率缩放窗口位置记忆..." -ForegroundColor Yellow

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
    Write-Host "[4/6] 已跳过多显示器拓扑缓存清理 (-OnlyUWP)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------
# 第五部分：清理主流第三方桌面应用窗口坐标（保留用户数据与设置）
# ---------------------------------------------------------
if (-not $OnlyUWP -and -not $SkipThirdParty) {
    Write-Host "[5/6] 正在清理浏览器、VS Code、Electron 与 qBittorrent 窗口坐标..." -ForegroundColor Yellow

    # 1. Chromium 内核浏览器（Edge, Chrome, Brave, Vivaldi）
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
                    Write-Warning "处理浏览器配置失败: $($_.FullName)"
                }
            }
        }
    }

    # 2. VS Code 窗口状态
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
            Write-Warning "处理 VS Code 配置失败: $vscodeStorage"
        }
    }

    # 3. 通用 Electron 应用窗口状态文件
    $electronStateFiles = @("window-state.json", "bounds-info.json", "window-state-main.json", ".window-state.json")
    Get-ChildItem -Path $env:AppData, $env:LocalAppData -Include $electronStateFiles -Recurse -Depth 3 -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
    }

    # 4. qBittorrent 窗口几何坐标
    $qbIni = "$env:AppData\qBittorrent\qBittorrent.ini"
    if (Test-Path $qbIni) {
        try {
            $filteredLines = (Get-Content $qbIni -Encoding UTF8) -notmatch '^.*Geometry=.*$'
            Save-Utf8NoBomWithBackup -FilePath $qbIni -Content ($filteredLines -join "`r`n")
        }
        catch {
            Write-Warning "处理 qBittorrent 配置失败: $qbIni"
        }
    }
}
else {
    Write-Host "[5/6] 已跳过第三方桌面应用窗口清理" -ForegroundColor DarkGray
}

# ---------------------------------------------------------
# 第六部分：重启桌面环境
# ---------------------------------------------------------
Write-Host "[6/6] 正在重启资源管理器..." -ForegroundColor Yellow
Start-Process explorer.exe

Write-Host "=== 全部窗口位置记录已重置完成！建议随后注销或重启一次以清空 DWM 内存缓存 ===" -ForegroundColor Green
