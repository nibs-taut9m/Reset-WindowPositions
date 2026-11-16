#Requires -RunAsAdministrator
<#
.SYNOPSIS
    重置 Windows 全局及主流桌面应用的窗口位置与尺寸记忆。
.DESCRIPTION
    在导出注册表备份后清理 Win32 ShellBags，删除 UWP settings.dat 中的 ApplicationView，
    并只删除 Helium User.dat 中能够明确命名的窗口键。GraphicsDrivers 拓扑缓存改为可选。
    对 Chromium、VS Code 和 Windows Terminal 的 JSON/JSONC 只做文本级属性删除，不重新序列化整个文件。
.PARAMETER Force
    跳过执行前的交互确认。
.PARAMETER SkipThirdParty
    不关闭、也不修改浏览器、VS Code、Electron 窗口状态文件和 qBittorrent。
.PARAMETER OnlyUWP
    只清理 UWP 配置单元、会话视图缓存和 Windows Terminal 状态。
    不会停止或重启资源管理器，也不会修改 ShellBags、显示器拓扑或第三方应用。
.PARAMETER ResetDisplayTopology
    可选开关。导出并删除 GraphicsDrivers 的 Configuration、Connectivity 和 ScaleFactors 子项。
    未指定此开关时不会执行，与 -OnlyUWP 同时指定时也不会执行。
.EXAMPLE
    .\Reset-WindowPositions_zh-CN.ps1
.EXAMPLE
    .\Reset-WindowPositions_zh-CN.ps1 -Force -SkipThirdParty
.EXAMPLE
    .\Reset-WindowPositions_zh-CN.ps1 -ResetDisplayTopology
#>

[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$SkipThirdParty,
    [switch]$OnlyUWP,
    [switch]$ResetDisplayTopology
)

# UI-REGION-BEGIN
$Ui = @{
    BannerStart                 = '=== 开始重置窗口位置与尺寸 ==='
    Cancelled                   = '已取消操作。'
    Prompt                      = '是否继续执行？(Y/N)'
    WarnFull                    = '此操作将关闭资源管理器、Microsoft Store（WinStore.App）、ApplicationFrameHost、Microsoft Edge、Google Chrome、Brave、Vivaldi、Opera、VS Code 和 qBittorrent。'
    WarnSkipThird               = '此操作将关闭资源管理器、Microsoft Store（WinStore.App）和 ApplicationFrameHost。浏览器、VS Code 和 qBittorrent 会保持打开。'
    WarnOnlyUwp                 = '此操作将关闭正在运行的 Microsoft Store（WinStore.App）和 ApplicationFrameHost。资源管理器、浏览器、VS Code 和 qBittorrent 会保持打开。'
    WarnWillCloseTerminal       = '若 Windows Terminal 或 OpenConsole 正在运行，将会关闭它们。'
    WarnInsideTerminal          = '当前会话正在 Windows Terminal 中运行，因此不会关闭 Windows Terminal 和 OpenConsole，并且在终端仍在运行时不会编辑 Terminal 状态文件。'
    WarnSaveWork                = '请先保存所有未保存的工作。'
    StepProcesses               = '[1/6] 正在停止目标进程...'
    StepShell                   = '[2/6] 正在清理资源管理器、ShellBags 与传统窗口位置流...'
    StepShellSkip               = '[2/6] 已跳过 Win32 与 ShellBags 清理。'
    StepUwp                     = '[3/6] 正在清理 UWP 配置单元、会话视图缓存和 Windows Terminal 窗口状态...'
    StepDisplay                 = '[4/6] 正在重置多显示器连接与 DPI 缩放缓存...'
    StepDisplaySkip             = '[4/6] 已跳过多显示器拓扑清理。'
    StepThird                   = '[5/6] 正在清理浏览器、VS Code、Electron 和 qBittorrent 的窗口坐标...'
    StepThirdSkip               = '[5/6] 已跳过第三方桌面应用清理。'
    StepShellRestore            = '[6/6] 正在恢复桌面外壳...'
    StepShellLeft               = '[6/6] 资源管理器保持运行，未重新启动。'
    StatusSucceeded             = '成功'
    StatusSkipped               = '已跳过'
    StatusFailed                = '失败'
    Summary                     = '汇总：成功 {s}，已跳过 {k}，失败 {f}。'
    FinishedFailures            = '执行结束，但存在失败项。请查看上面的汇总。如果资源管理器曾被停止，脚本仍会尝试恢复桌面外壳。'
    FinishedSkips               = '执行结束，有步骤被跳过，且没有记录失败。请先查看汇总，不要默认所有缓存都已重置。'
    FinishedOk                  = '执行结束。请求的清理已完成，没有跳过项，也没有失败项。仍建议注销或重启，以清除桌面窗口管理器的内存缓存。'
    AutoRestartDisabled         = '清理期间已将 Winlogon AutoRestartShell 设为 0。'
    AutoRestartDisableFailed    = '无法关闭 Winlogon AutoRestartShell：{0}'
    AutoRestartRestored         = '已将 Winlogon AutoRestartShell 恢复为原值。'
    AutoRestartRestoreFailed    = '无法恢复 Winlogon AutoRestartShell。错误：{0}。原先是否存在该值：{1}。类型：{2}。值：{3}。请手动恢复 HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\AutoRestartShell。'
    ProcessesStopRequested      = '已请求停止这些进程：{0}'
    ProcessesStillRunning       = '发出停止请求后，这些进程仍在运行：{0}'
    TerminalLeftOpen            = '因为设置了 WT_SESSION，所以没有关闭 Windows Terminal。在终端仍在运行时，不会编辑 Terminal 状态文件。'
    ExplorerStopped             = '资源管理器已停止，并且在开始清理其注册表项时仍然处于停止状态。'
    ExplorerStopFailed          = '多次尝试后，资源管理器仍在运行。'
    ExplorerRestarted           = '资源管理器当时没有运行，因此已重新启动它。'
    ExplorerAlreadyRunning      = '资源管理器已在运行，因此没有再启动一个实例。'
    ExplorerRestartFailed       = '无法启动资源管理器：{0}'
    ShellCleanup                = '已导出并清理资源管理器窗口状态。备份目录：{0}。删除的项：{1}。删除的值：{2}。'
    ShellCleanupFailed          = '清理资源管理器窗口状态失败：{0}'
    ShellSkippedOnlyUwp         = '因为指定了 -OnlyUWP，已跳过 Win32 与 ShellBags 清理。'
    ShellSkippedExplorer        = '因为资源管理器仍在运行，没有删除 ShellBags 和 Streams。'
    SessionCaches               = '已删除的会话与 AppModel 视图缓存项：{0}'
    SessionCachesFailed         = '清理会话或 AppModel 视图缓存失败：{0}'
    UwpSummary                  = 'UWP 程序包：尝试 {0}，已加载 {1}，已清理 {2}，已跳过 {3}（使用中 {4}，失败 {5}）。'
    UwpNone                     = '未找到 UWP settings.dat 或 Helium User.dat 配置单元。'
    UwpInUse                    = 'UWP 配置单元因文件正在使用而跳过：{0}'
    UwpDetail                   = 'UWP 配置单元错误：{0}'
    UwpStopped                  = '因为有配置单元未能卸载，已停止继续加载 UWP 配置单元：{0}'
    UwpSkippedProcesses         = '因为这些进程仍在运行，已跳过 UWP 配置单元清理：{0}'
    WtSummary                   = 'Windows Terminal 文件已更新：{0}。未改动：{1}。'
    WtNone                      = '未找到 Windows Terminal 正式版或预览版的 LocalState 文件。'
    WtUnsafe                    = '已跳过无法安全编辑的 Windows Terminal 文件：{0}（{1}）'
    WtFailed                    = '更新 Windows Terminal 文件失败：{0}（{1}）'
    WtSkippedLive               = '因为当前会话正在 Windows Terminal（WT_SESSION）中运行，未编辑 Windows Terminal 状态文件。请先关闭 Terminal，或从 conhost / powershell.exe 运行。'
    WtSkippedProcesses          = '因为这些进程仍在运行，已跳过 Windows Terminal 状态清理：{0}'
    DisplayCleanup              = '已导出并清理显示器拓扑缓存。备份目录：{0}。删除的子项：{1}。'
    DisplayCleanupFailed        = '清理显示器拓扑失败：{0}'
    DisplaySkippedNotRequested  = '未更改显示器拓扑。若要导出并清除 GraphicsDrivers 的 Configuration、Connectivity 和 ScaleFactors，请加上 -ResetDisplayTopology。'
    DisplaySkippedOnlyUwp       = '因为指定了 -OnlyUWP，未更改显示器拓扑。'
    ThirdSkippedOnlyUwp         = '因为指定了 -OnlyUWP，已跳过第三方应用清理。'
    ThirdSkippedFlag            = '因为指定了 -SkipThirdParty，已跳过第三方应用清理。'
    ChromiumSummary             = 'Chromium 与 Opera 首选项已更新：{0}。未改动：{1}。'
    ChromiumNone                = '未找到 Chromium 或 Opera 的首选项文件。'
    ChromiumUnsafe              = '已跳过无法安全编辑的 Chromium 或 Opera 首选项：{0}（{1}）'
    ChromiumFailed              = '更新 Chromium 或 Opera 首选项失败：{0}（{1}）'
    ChromiumSkippedProcesses    = '因为这些进程仍在运行，已跳过 Chromium 与 Opera 首选项清理：{0}'
    VsCodeSummary               = 'VS Code storage.json 已更新：{0}。未改动：{1}。'
    VsCodeNone                  = '未找到 VS Code storage.json。'
    VsCodeUnsafe                = '已跳过无法安全编辑的 VS Code storage.json：{0}（{1}）'
    VsCodeFailed                = '更新 VS Code storage.json 失败：{0}（{1}）'
    VsCodeSkippedProcesses      = '因为这些进程仍在运行，已跳过 VS Code storage.json 清理：{0}'
    ElectronSummary             = '已备份（仅当 .bak 尚不存在时）并删除 Electron 窗口状态文件：{0}'
    ElectronNone                = '未找到 Electron 窗口状态文件。'
    ElectronFailed              = '备份或删除 Electron 窗口状态文件失败：{0}（{1}）'
    QbUpdated                   = '已删除 qBittorrent 的 Geometry 行。仅当 .bak 尚不存在时才创建备份。'
    QbUnchanged                 = 'qBittorrent.ini 中没有需要删除的 Geometry 行。'
    QbNone                      = '未找到 qBittorrent.ini。'
    QbFailed                    = '更新 qBittorrent.ini 失败：{0}'
    QbSkippedProcesses          = '因为这些进程仍在运行，已跳过 qBittorrent Geometry 清理：{0}'
    Unexpected                  = '意外错误：{0}'
}
# UI-REGION-END

# SHARED-REGION-BEGIN
function New-Detail {
    param([string[]]$Parts)
    $safe = New-Object System.Collections.Generic.List[string]
    foreach ($part in @($Parts)) {
        [void]$safe.Add([string]$part)
    }
    return ($safe.ToArray() -join [string]([char]0x1E))
}

function Add-WorkItem {
    param(
        $List,
        [string]$Status,
        [string]$Code,
        [string]$Subject
    )
    [void]$List.Add([pscustomobject]@{
            Status  = $Status
            Code    = $Code
            Subject = $Subject
        })
}

function Format-WorkLine {
    param($Item)
    $statusKey = 'Status' + [string]$Item.Status
    $statusLabel = [string]$Ui[$statusKey]
    if ([string]::IsNullOrEmpty($statusLabel)) {
        $statusLabel = [string]$Item.Status
    }
    $template = [string]$Ui[$Item.Code]
    if ([string]::IsNullOrEmpty($template)) {
        $template = [string]$Item.Code
    }
    $text = $template
    if (-not [string]::IsNullOrEmpty([string]$Item.Subject)) {
        $parts = ([string]$Item.Subject).Split([char]0x1E)
        for ($index = 0; $index -lt $parts.Count; $index++) {
            $token = '{' + $index + '}'
            $text = $text.Replace($token, [string]$parts[$index])
        }
    }
    return ('{0}: {1}' -f $statusLabel, $text)
}

function Test-AtJsoncChar {
    param($State, [char]$Char)
    if ($State.i -ge $State.n) {
        return $false
    }
    return ($State.text[$State.i] -eq $Char)
}

function Skip-JsoncTrivia {
    param($State)
    while ($State.i -lt $State.n) {
        $c = $State.text[$State.i]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq "`r" -or $c -eq "`n" -or $c -eq [char]0xFEFF) {
            $State.i = $State.i + 1
            continue
        }
        if ($c -eq '/') {
            if (($State.i + 1) -ge $State.n) {
                throw "Unexpected '/' at index $($State.i)"
            }
            $next = $State.text[$State.i + 1]
            if ($next -eq '/') {
                $State.i = $State.i + 2
                while ($State.i -lt $State.n -and $State.text[$State.i] -ne "`n") {
                    $State.i = $State.i + 1
                }
                continue
            }
            if ($next -eq '*') {
                $State.i = $State.i + 2
                $closed = $false
                while ($State.i -lt $State.n) {
                    if ($State.text[$State.i] -eq '*' -and ($State.i + 1) -lt $State.n -and $State.text[$State.i + 1] -eq '/') {
                        $State.i = $State.i + 2
                        $closed = $true
                        break
                    }
                    $State.i = $State.i + 1
                }
                if (-not $closed) {
                    throw "Unterminated block comment at index $($State.i)"
                }
                continue
            }
            throw "Unexpected '/' at index $($State.i)"
        }
        break
    }
}

function Read-JsoncString {
    param($State)
    if (-not (Test-AtJsoncChar -State $State -Char '"')) {
        throw "Expected a string at index $($State.i)"
    }
    $State.i = $State.i + 1
    $sb = New-Object System.Text.StringBuilder
    while ($State.i -lt $State.n) {
        $c = $State.text[$State.i]
        if ($c -eq '"') {
            $State.i = $State.i + 1
            return $sb.ToString()
        }
        if ($c -eq '\') {
            $State.i = $State.i + 1
            if ($State.i -ge $State.n) {
                throw "Unterminated escape at index $($State.i)"
            }
            $escape = $State.text[$State.i]
            if ($escape -eq '"') { [void]$sb.Append('"') }
            elseif ($escape -eq '\') { [void]$sb.Append('\') }
            elseif ($escape -eq '/') { [void]$sb.Append('/') }
            elseif ($escape -eq 'b') { [void]$sb.Append([char]8) }
            elseif ($escape -eq 'f') { [void]$sb.Append([char]12) }
            elseif ($escape -eq 'n') { [void]$sb.Append([char]10) }
            elseif ($escape -eq 'r') { [void]$sb.Append([char]13) }
            elseif ($escape -eq 't') { [void]$sb.Append([char]9) }
            elseif ($escape -eq 'u') {
                if (($State.i + 4) -ge $State.n) {
                    throw "Bad unicode escape at index $($State.i)"
                }
                $hex = $State.text.Substring($State.i + 1, 4)
                if ($hex -notmatch '^[0-9a-fA-F]{4}$') {
                    throw "Bad unicode escape at index $($State.i)"
                }
                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                $State.i = $State.i + 4
            }
            else {
                throw "Bad escape at index $($State.i)"
            }
            $State.i = $State.i + 1
            continue
        }
        if ([int]$c -lt 32) {
            throw "Unescaped control character at index $($State.i)"
        }
        [void]$sb.Append($c)
        $State.i = $State.i + 1
    }
    throw "Unterminated string at index $($State.i)"
}

function Read-JsoncLiteral {
    param($State, [string]$Word)
    for ($index = 0; $index -lt $Word.Length; $index++) {
        if ($State.i -ge $State.n -or $State.text[$State.i] -ne $Word[$index]) {
            throw "Invalid literal at index $($State.i)"
        }
        $State.i = $State.i + 1
    }
}

function Read-JsoncNumber {
    param($State)
    if ($State.i -ge $State.n) {
        throw "Unexpected end of JSON at index $($State.i)"
    }
    if ($State.text[$State.i] -eq '-') {
        $State.i = $State.i + 1
    }
    if ($State.i -ge $State.n -or $State.text[$State.i] -lt '0' -or $State.text[$State.i] -gt '9') {
        throw "Invalid number at index $($State.i)"
    }
    if ($State.text[$State.i] -eq '0') {
        $State.i = $State.i + 1
    }
    else {
        while ($State.i -lt $State.n -and $State.text[$State.i] -ge '0' -and $State.text[$State.i] -le '9') {
            $State.i = $State.i + 1
        }
    }
    if ($State.i -lt $State.n -and $State.text[$State.i] -eq '.') {
        $State.i = $State.i + 1
        $digits = 0
        while ($State.i -lt $State.n -and $State.text[$State.i] -ge '0' -and $State.text[$State.i] -le '9') {
            $State.i = $State.i + 1
            $digits = $digits + 1
        }
        if ($digits -eq 0) {
            throw "Invalid number at index $($State.i)"
        }
    }
    if ($State.i -lt $State.n -and ($State.text[$State.i] -eq 'e' -or $State.text[$State.i] -eq 'E')) {
        $State.i = $State.i + 1
        if ($State.i -lt $State.n -and ($State.text[$State.i] -eq '+' -or $State.text[$State.i] -eq '-')) {
            $State.i = $State.i + 1
        }
        $digits = 0
        while ($State.i -lt $State.n -and $State.text[$State.i] -ge '0' -and $State.text[$State.i] -le '9') {
            $State.i = $State.i + 1
            $digits = $digits + 1
        }
        if ($digits -eq 0) {
            throw "Invalid number at index $($State.i)"
        }
    }
}

function New-JsoncPath {
    param(
        [System.Collections.Generic.List[string]]$Parent,
        [string]$Key
    )
    $next = New-Object 'System.Collections.Generic.List[string]'
    if ($null -ne $Parent) {
        foreach ($item in $Parent) {
            [void]$next.Add([string]$item)
        }
    }
    [void]$next.Add([string]$Key)
    return ,$next
}

function Test-JsoncPathMatch {
    param(
        [System.Collections.Generic.List[string]]$Left,
        [System.Collections.Generic.List[string]]$Right
    )
    $leftCount = 0
    $rightCount = 0
    if ($null -ne $Left) { $leftCount = $Left.Count }
    if ($null -ne $Right) { $rightCount = $Right.Count }
    if ($leftCount -ne $rightCount) {
        return $false
    }
    for ($index = 0; $index -lt $leftCount; $index++) {
        if ($Left[$index] -cne $Right[$index]) {
            return $false
        }
    }
    return $true
}

function Read-JsoncValue {
    param(
        $State,
        [System.Collections.Generic.List[string]]$Path
    )
    Skip-JsoncTrivia -State $State
    if ($State.i -ge $State.n) {
        throw "Unexpected end of JSON at index $($State.i)"
    }
    $c = $State.text[$State.i]
    if ($c -eq '{') {
        Read-JsoncObject -State $State -Path $Path
        return
    }
    if ($c -eq '[') {
        Read-JsoncArray -State $State -Path $Path
        return
    }
    if ($c -eq '"') {
        [void](Read-JsoncString -State $State)
        return
    }
    if ($c -eq 't') {
        Read-JsoncLiteral -State $State -Word 'true'
        return
    }
    if ($c -eq 'f') {
        Read-JsoncLiteral -State $State -Word 'false'
        return
    }
    if ($c -eq 'n') {
        Read-JsoncLiteral -State $State -Word 'null'
        return
    }
    if ($c -eq '-' -or ($c -ge '0' -and $c -le '9')) {
        Read-JsoncNumber -State $State
        return
    }
    throw "Unexpected character at index $($State.i)"
}

function Read-JsoncArray {
    param(
        $State,
        [System.Collections.Generic.List[string]]$Path
    )
    if (-not (Test-AtJsoncChar -State $State -Char '[')) {
        throw "Expected '[' at index $($State.i)"
    }
    $State.i = $State.i + 1
    Skip-JsoncTrivia -State $State
    if (Test-AtJsoncChar -State $State -Char ']') {
        $State.i = $State.i + 1
        return
    }
    while ($true) {
        Read-JsoncValue -State $State -Path $Path
        Skip-JsoncTrivia -State $State
        if (Test-AtJsoncChar -State $State -Char ',') {
            $State.i = $State.i + 1
            Skip-JsoncTrivia -State $State
            if (Test-AtJsoncChar -State $State -Char ']') {
                $State.i = $State.i + 1
                return
            }
            continue
        }
        if (Test-AtJsoncChar -State $State -Char ']') {
            $State.i = $State.i + 1
            return
        }
        throw "Expected ',' or ']' at index $($State.i)"
    }
}

function Read-JsoncObject {
    param(
        $State,
        [System.Collections.Generic.List[string]]$Path
    )
    if (-not (Test-AtJsoncChar -State $State -Char '{')) {
        throw "Expected '{' at index $($State.i)"
    }
    $State.i = $State.i + 1
    Skip-JsoncTrivia -State $State
    if (Test-AtJsoncChar -State $State -Char '}') {
        $State.i = $State.i + 1
        return
    }
    $pendingComma = -1
    while ($true) {
        Skip-JsoncTrivia -State $State
        if (-not (Test-AtJsoncChar -State $State -Char '"')) {
            throw "Expected a property name at index $($State.i)"
        }
        $keyStart = [int]$State.i
        $key = [string](Read-JsoncString -State $State)
        Skip-JsoncTrivia -State $State
        if (-not (Test-AtJsoncChar -State $State -Char ':')) {
            throw "Expected ':' at index $($State.i)"
        }
        $State.i = $State.i + 1
        $childPath = New-JsoncPath -Parent $Path -Key $key
        Read-JsoncValue -State $State -Path $childPath
        $valueEnd = [int]$State.i
        Skip-JsoncTrivia -State $State
        $trailingComma = -1
        if (Test-AtJsoncChar -State $State -Char ',') {
            $trailingComma = [int]$State.i
            $State.i = $State.i + 1
        }
        Skip-JsoncTrivia -State $State
        $atEnd = ($State.i -ge $State.n) -or (Test-AtJsoncChar -State $State -Char '}')
        if ($null -eq $State.match) {
            $matched = $false
            foreach ($rule in $State.rules) {
                if ($rule.Name -cne $key) {
                    continue
                }
                if (Test-JsoncPathMatch -Left $rule.ParentPath -Right $Path) {
                    $matched = $true
                    break
                }
            }
            if ($matched) {
                $commaPos = -1
                if ($trailingComma -ge 0 -and -not $atEnd) {
                    $commaPos = $trailingComma
                }
                elseif ($pendingComma -ge 0) {
                    $commaPos = $pendingComma
                }
                elseif ($trailingComma -ge 0) {
                    $commaPos = $trailingComma
                }
                if ($commaPos -ge $keyStart -and $commaPos -lt $valueEnd) {
                    throw "Comma selected inside a JSON value at index $commaPos"
                }
                $State.match = [pscustomobject]@{
                    KeyStart = $keyStart
                    ValueEnd = $valueEnd
                    Comma    = [int]$commaPos
                }
            }
        }
        if ($atEnd) {
            if (Test-AtJsoncChar -State $State -Char '}') {
                $State.i = $State.i + 1
                return
            }
            throw "Unterminated object at index $($State.i)"
        }
        if ($trailingComma -lt 0) {
            throw "Expected a comma at index $($State.i)"
        }
        $pendingComma = $trailingComma
    }
}

function Remove-FirstJsoncProperty {
    param(
        [AllowEmptyString()][string]$Text,
        $Rules
    )
    $state = @{
        text  = $Text
        n     = $Text.Length
        i     = 0
        rules = $Rules
        match = $null
    }
    try {
        Skip-JsoncTrivia -State $state
        if ($state.i -ge $state.n) {
            return [pscustomobject]@{ Ok = $true; Changed = $false; Text = $Text; Error = $null }
        }
        $root = New-Object 'System.Collections.Generic.List[string]'
        Read-JsoncValue -State $state -Path $root
        Skip-JsoncTrivia -State $state
        if ($state.i -lt $state.n) {
            throw "Trailing content at index $($state.i)"
        }
    }
    catch {
        return [pscustomobject]@{ Ok = $false; Changed = $false; Text = $Text; Error = $_.Exception.Message }
    }

    if ($null -eq $state.match) {
        return [pscustomobject]@{ Ok = $true; Changed = $false; Text = $Text; Error = $null }
    }

    $match = $state.match
    if ([int]$match.ValueEnd -lt [int]$match.KeyStart) {
        return [pscustomobject]@{ Ok = $false; Changed = $false; Text = $Text; Error = 'JSON removal range is invalid.' }
    }
    $ranges = New-Object System.Collections.Generic.List[object]
    [void]$ranges.Add([pscustomobject]@{
            Start  = [int]$match.KeyStart
            Length = [int]($match.ValueEnd - $match.KeyStart)
        })
    if ([int]$match.Comma -ge 0) {
        [void]$ranges.Add([pscustomobject]@{
                Start  = [int]$match.Comma
                Length = 1
            })
    }
    $ordered = @($ranges | Sort-Object Start)
    $sb = New-Object System.Text.StringBuilder
    $cursor = 0
    foreach ($range in $ordered) {
        if ($range.Start -lt $cursor) {
            continue
        }
        if ($range.Start -gt $Text.Length -or ($range.Start + $range.Length) -gt $Text.Length) {
            return [pscustomobject]@{ Ok = $false; Changed = $false; Text = $Text; Error = 'JSON removal range is outside the file.' }
        }
        if ($range.Start -gt $cursor) {
            [void]$sb.Append($Text.Substring($cursor, $range.Start - $cursor))
        }
        $cursor = $range.Start + $range.Length
    }
    if ($cursor -lt $Text.Length) {
        [void]$sb.Append($Text.Substring($cursor))
    }
    return [pscustomobject]@{ Ok = $true; Changed = $true; Text = $sb.ToString(); Error = $null }
}

function Get-JsoncRuleList {
    param($Rules)
    $normalized = New-Object System.Collections.Generic.List[object]
    $incoming = New-Object System.Collections.Generic.List[object]
    if ($Rules -is [System.Collections.IDictionary] -or $Rules -is [string]) {
        [void]$incoming.Add($Rules)
    }
    elseif ($null -ne $Rules) {
        foreach ($rule in $Rules) {
            if ($null -ne $rule) {
                [void]$incoming.Add($rule)
            }
        }
    }
    foreach ($rule in $incoming) {
        if ($null -eq $rule) {
            continue
        }
        $name = $null
        $rawParent = $null
        if ($rule -is [System.Collections.IDictionary]) {
            $name = [string]$rule['Name']
            if ($rule.Contains('ParentPath')) {
                $rawParent = $rule['ParentPath']
            }
        }
        else {
            $name = [string]$rule.Name
            $rawParent = $rule.ParentPath
        }
        $parent = New-Object 'System.Collections.Generic.List[string]'
        if ($rawParent -is [string]) {
            [void]$parent.Add([string]$rawParent)
        }
        elseif ($null -ne $rawParent) {
            foreach ($item in $rawParent) {
                if ($null -ne $item) {
                    [void]$parent.Add([string]$item)
                }
            }
        }
        [void]$normalized.Add([pscustomobject]@{
                Name       = $name
                ParentPath = $parent
            })
    }
    return ,$normalized
}

function Remove-JsoncProperties {
    <#
        Removes object properties from JSON or JSONC text.
        Rules are hashtables: Name plus ParentPath (ancestor object keys, empty for the root).
        Comments, strings, key order, and unmatched values are left as they appear.
        Returns Ok, Changed, Text, and Error. On failure Text is the original text.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Text,
        [Parameter(Mandatory = $true)]
        $Rules
    )
    $normalized = Get-JsoncRuleList -Rules $Rules
    $current = $Text
    $changed = $false
    for ($guard = 0; $guard -lt 10000; $guard++) {
        $step = Remove-FirstJsoncProperty -Text $current -Rules $normalized
        if (-not $step.Ok) {
            return [pscustomobject]@{ Ok = $false; Changed = $false; Text = $Text; Error = $step.Error }
        }
        if (-not $step.Changed) {
            return [pscustomobject]@{ Ok = $true; Changed = $changed; Text = $current; Error = $null }
        }
        if ($step.Text -eq $current) {
            return [pscustomobject]@{ Ok = $false; Changed = $false; Text = $Text; Error = 'JSON edit made no progress.' }
        }
        $current = [string]$step.Text
        $changed = $true
    }
    return [pscustomobject]@{ Ok = $false; Changed = $false; Text = $Text; Error = 'Too many JSON properties to remove.' }
}

function Backup-FileOnce {
    param([Parameter(Mandatory = $true)][string]$FilePath)
    $bak = $FilePath + '.bak'
    if (-not (Test-Path -LiteralPath $bak)) {
        Copy-Item -LiteralPath $FilePath -Destination $bak -ErrorAction Stop
    }
}

function Save-Utf8NoBomWithBackup {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )
    Backup-FileOnce -FilePath $FilePath
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($FilePath, $Content, $utf8NoBom)
}

function Edit-JsoncPropertiesFile {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)]$Rules
    )
    if (-not (Test-Path -LiteralPath $FilePath)) {
        return [pscustomobject]@{ Status = 'Missing'; Path = $FilePath; Error = $null }
    }
    try {
        $raw = [System.IO.File]::ReadAllText($FilePath)
        $edited = Remove-JsoncProperties -Text $raw -Rules $Rules
        if (-not $edited.Ok) {
            return [pscustomobject]@{ Status = 'Unsafe'; Path = $FilePath; Error = $edited.Error }
        }
        if (-not $edited.Changed) {
            return [pscustomobject]@{ Status = 'Unchanged'; Path = $FilePath; Error = $null }
        }
        Save-Utf8NoBomWithBackup -FilePath $FilePath -Content $edited.Text
        return [pscustomobject]@{ Status = 'Updated'; Path = $FilePath; Error = $null }
    }
    catch {
        return [pscustomobject]@{ Status = 'Failed'; Path = $FilePath; Error = $_.Exception.Message }
    }
}

function Add-FileEditResults {
    param(
        $List,
        [string]$SummaryCode,
        [string]$NoneCode,
        [string]$UnsafeCode,
        [string]$FailedCode,
        $Results
    )
    $items = @($Results | Where-Object { $null -ne $_ })
    $present = @($items | Where-Object { $_.Status -ne 'Missing' })
    if ($present.Count -eq 0) {
        Add-WorkItem -List $List -Status 'Skipped' -Code $NoneCode -Subject ''
        return
    }
    $updated = @($present | Where-Object { $_.Status -eq 'Updated' })
    $unchanged = @($present | Where-Object { $_.Status -eq 'Unchanged' })
    $unsafe = @($present | Where-Object { $_.Status -eq 'Unsafe' })
    $failed = @($present | Where-Object { $_.Status -eq 'Failed' })
    if ($updated.Count -gt 0 -or ($unsafe.Count -eq 0 -and $failed.Count -eq 0)) {
        Add-WorkItem -List $List -Status 'Succeeded' -Code $SummaryCode -Subject (New-Detail -Parts @([string]$updated.Count, [string]$unchanged.Count))
    }
    foreach ($item in $unsafe) {
        Add-WorkItem -List $List -Status 'Skipped' -Code $UnsafeCode -Subject (New-Detail -Parts @([string]$item.Path, [string]$item.Error))
    }
    foreach ($item in $failed) {
        Add-WorkItem -List $List -Status 'Failed' -Code $FailedCode -Subject (New-Detail -Parts @([string]$item.Path, [string]$item.Error))
    }
}

function Invoke-RegCommand {
    <#
        Each argument is a separate process argument. The runtime quotes arguments that
        contain spaces, so registry paths and hive files are not concatenated by hand.
    #>
    param([Parameter(Mandatory = $true)][string[]]$Arguments)
    $exe = 'reg.exe'
    if (-not [string]::IsNullOrEmpty([string]$env:SystemRoot)) {
        $candidate = Join-Path $env:SystemRoot 'System32\reg.exe'
        if (Test-Path -LiteralPath $candidate) {
            $exe = $candidate
        }
    }
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $exe @Arguments 2>&1 | ForEach-Object { $_.ToString() }
        return [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output   = ($output -join "`n")
        }
    }
    finally {
        $ErrorActionPreference = $previous
    }
}

function Test-FileInUse {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return $false
    }
    $stream = $null
    try {
        $stream = [System.IO.File]::Open(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::None)
        return $false
    }
    catch [System.IO.IOException] {
        return $true
    }
    catch {
        return $false
    }
    finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function ConvertTo-RegExePath {
    param([Parameter(Mandatory = $true)][string]$PsPath)
    if ($PsPath -like 'HKCU:*') {
        return 'HKCU\' + $PsPath.Substring(5).TrimStart(':', '\')
    }
    if ($PsPath -like 'HKLM:*') {
        return 'HKLM\' + $PsPath.Substring(5).TrimStart(':', '\')
    }
    return $PsPath
}

function New-TimestampedBackupDirectory {
    param([Parameter(Mandatory = $true)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) {
        New-Item -ItemType Directory -Path $Root -Force | Out-Null
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $Root $stamp
    $suffix = 0
    while (Test-Path -LiteralPath $dir) {
        $suffix = $suffix + 1
        $dir = Join-Path $Root ('{0}-{1:d2}' -f $stamp, $suffix)
    }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

function Export-RegistryKeyBackups {
    param(
        [string[]]$Keys,
        [Parameter(Mandatory = $true)][string]$BackupDirectory
    )
    if (-not (Test-Path -LiteralPath $BackupDirectory)) {
        New-Item -ItemType Directory -Path $BackupDirectory -Force | Out-Null
    }
    $exported = New-Object System.Collections.Generic.List[string]
    $missing = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    foreach ($key in @($Keys)) {
        if ([string]::IsNullOrEmpty([string]$key)) {
            continue
        }
        if (-not (Test-Path -LiteralPath $key)) {
            [void]$missing.Add($key)
            continue
        }
        $native = ConvertTo-RegExePath -PsPath $key
        $stem = ($native -replace '[\\/:*?"<>|]', '_')
        $out = Join-Path $BackupDirectory ($stem + '.reg')
        if (Test-Path -LiteralPath $out) {
            [void]$failed.Add('refusing to overwrite ' + $out)
            continue
        }
        $result = Invoke-RegCommand -Arguments @('export', $native, $out)
        if ($result.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $out)) {
            if (Test-Path -LiteralPath $out) {
                Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
            }
            [void]$failed.Add($native + ' : ' + [string]$result.Output)
        }
        else {
            [void]$exported.Add($out)
        }
    }
    return [pscustomobject]@{
        Exported = $exported
        Missing  = $missing
        Failed   = $failed
    }
}

function Suspend-ExplorerAutoRestart {
    $result = [ordered]@{
        Ok       = $false
        Changed  = $false
        HadValue = $false
        Value    = $null
        Kind     = $null
        Error    = $null
    }
    $base = $null
    try {
        $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon',
            $true)
        if ($null -eq $base) {
            throw 'Winlogon key was not found or is not writable.'
        }
        $had = $false
        foreach ($name in @($base.GetValueNames())) {
            if ($name -eq 'AutoRestartShell') {
                $had = $true
                break
            }
        }
        if ($had) {
            $result.HadValue = $true
            $result.Kind = [string]$base.GetValueKind('AutoRestartShell')
            $result.Value = $base.GetValue('AutoRestartShell')
        }
        $base.SetValue('AutoRestartShell', [int]0, [Microsoft.Win32.RegistryValueKind]::DWord)
        $result.Changed = $true
        $result.Ok = $true
    }
    catch {
        $result.Error = $_.Exception.Message
        if (-not $result.Changed) {
            $result.Ok = $false
        }
    }
    finally {
        if ($null -ne $base) {
            $base.Close()
        }
    }
    return [pscustomobject]$result
}

function Resume-ExplorerAutoRestart {
    param($State)
    $base = $null
    try {
        $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
            'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon',
            $true)
        if ($null -eq $base) {
            throw 'Winlogon key was not found or is not writable.'
        }
        if (-not $State.HadValue) {
            $base.DeleteValue('AutoRestartShell', $false)
        }
        else {
            $kind = [Microsoft.Win32.RegistryValueKind]::DWord
            if (-not [string]::IsNullOrEmpty([string]$State.Kind)) {
                $kind = [Enum]::Parse([Microsoft.Win32.RegistryValueKind], [string]$State.Kind)
            }
            $base.SetValue('AutoRestartShell', $State.Value, $kind)
        }
        return [pscustomobject]@{ Ok = $true; Error = $null }
    }
    catch {
        return [pscustomobject]@{ Ok = $false; Error = $_.Exception.Message }
    }
    finally {
        if ($null -ne $base) {
            $base.Close()
        }
    }
}

function Test-ProcessRunning {
    param([Parameter(Mandatory = $true)][string]$Name)
    $found = Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ }
    return ($null -ne $found)
}

function Stop-ExplorerUntilGone {
    param([int]$MaxAttempts = 10)
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        if (-not (Test-ProcessRunning -Name 'explorer')) {
            Start-Sleep -Milliseconds 400
            if (-not (Test-ProcessRunning -Name 'explorer')) {
                return $true
            }
        }
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & taskkill.exe /F /IM 'explorer.exe' 2>$null | Out-Null
        }
        catch {
        }
        finally {
            $ErrorActionPreference = $previous
        }
        Start-Sleep -Milliseconds 400
    }
    return -not (Test-ProcessRunning -Name 'explorer')
}

function Start-ExplorerIfNotRunning {
    if (Test-ProcessRunning -Name 'explorer') {
        return [pscustomobject]@{ Started = $false; AlreadyRunning = $true; Error = $null }
    }
    try {
        Start-Process -FilePath 'explorer.exe' -ErrorAction Stop | Out-Null
        return [pscustomobject]@{ Started = $true; AlreadyRunning = $false; Error = $null }
    }
    catch {
        return [pscustomobject]@{ Started = $false; AlreadyRunning = $false; Error = $_.Exception.Message }
    }
}

function Stop-ImageNames {
    param([string[]]$Names)
    foreach ($name in @($Names)) {
        if ([string]::IsNullOrEmpty([string]$name)) {
            continue
        }
        Stop-Process -Name $name -Force -ErrorAction SilentlyContinue
        $image = $name
        if ($image -notlike '*.exe') {
            $image = $name + '.exe'
        }
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & taskkill.exe /F /IM $image 2>$null | Out-Null
        }
        catch {
        }
        finally {
            $ErrorActionPreference = $previous
        }
    }
    Start-Sleep -Milliseconds 300
    return @(Get-RunningImageNames -Names $Names)
}

function Get-RunningImageNames {
    param([string[]]$Names)
    $running = New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Names)) {
        if ([string]::IsNullOrEmpty([string]$name)) {
            continue
        }
        $procName = $name -replace '\.exe$', ''
        if ([string]::IsNullOrEmpty($procName)) {
            continue
        }
        if ((Test-ProcessRunning -Name $procName) -and ($running -notcontains $procName)) {
            [void]$running.Add($procName)
        }
    }
    return @($running.ToArray())
}

function Clear-ExplorerWindowRegistry {
    param([Parameter(Mandatory = $true)][string]$BackupDirectory)
    $exportKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StreamMRU',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\WindowPosition',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\MMStuckRects3',
        'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU',
        'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags',
        'HKCU:\Software\Microsoft\Windows\Shell\BagMRU',
        'HKCU:\Software\Microsoft\Windows\Shell\Bags'
    )
    $deleteKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams\Defaults',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StreamMRU',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\WindowPosition',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\MMStuckRects3',
        'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU',
        'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags',
        'HKCU:\Software\Microsoft\Windows\Shell\BagMRU',
        'HKCU:\Software\Microsoft\Windows\Shell\Bags'
    )
    $propertyEdits = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Names = @('TaskbarRestoredPlacement', 'WindowPlacement', 'FolderViewOptions') },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams\Desktop'; Names = @('TaskbarWinXp') },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\Shell\Bags\1\Desktop'; Names = @('FFlags') }
    )
    $export = Export-RegistryKeyBackups -Keys $exportKeys -BackupDirectory $BackupDirectory
    if ($export.Failed.Count -gt 0) {
        return [pscustomobject]@{
            Ok                = $false
            BackupDirectory   = $BackupDirectory
            DeletedKeys       = 0
            RemovedProperties = 0
            Error             = ('export failed: ' + (($export.Failed.ToArray()) -join ' | '))
        }
    }
    $removedProperties = 0
    $deletedKeys = 0
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($edit in $propertyEdits) {
        if (-not (Test-Path -LiteralPath $edit.Path)) {
            continue
        }
        try {
            $item = Get-Item -LiteralPath $edit.Path -ErrorAction Stop
            $existing = @($item.Property)
            foreach ($propName in @($edit.Names)) {
                $has = $false
                foreach ($existingName in $existing) {
                    if ($existingName -eq $propName) {
                        $has = $true
                        break
                    }
                }
                if ($has) {
                    Remove-ItemProperty -LiteralPath $edit.Path -Name $propName -ErrorAction Stop
                    $removedProperties = $removedProperties + 1
                }
            }
        }
        catch {
            [void]$errors.Add($edit.Path + ': ' + $_.Exception.Message)
        }
    }
    foreach ($key in $deleteKeys) {
        if (-not (Test-Path -LiteralPath $key)) {
            continue
        }
        try {
            Remove-Item -LiteralPath $key -Recurse -Force -ErrorAction Stop
            $deletedKeys = $deletedKeys + 1
        }
        catch {
            [void]$errors.Add($key + ': ' + $_.Exception.Message)
        }
    }
    return [pscustomobject]@{
        Ok                = ($errors.Count -eq 0)
        BackupDirectory   = $BackupDirectory
        DeletedKeys       = $deletedKeys
        RemovedProperties = $removedProperties
        Error             = ($errors.ToArray() -join ' | ')
    }
}

function Clear-DisplayTopology {
    param([Parameter(Mandatory = $true)][string]$BackupDirectory)
    $parents = @(
        'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration',
        'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Connectivity',
        'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\ScaleFactors'
    )
    $export = Export-RegistryKeyBackups -Keys $parents -BackupDirectory $BackupDirectory
    if ($export.Failed.Count -gt 0) {
        return [pscustomobject]@{
            Ok              = $false
            BackupDirectory = $BackupDirectory
            DeletedKeys     = 0
            Error           = ('export failed: ' + (($export.Failed.ToArray()) -join ' | '))
        }
    }
    $deleted = 0
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($parent in $parents) {
        if (-not (Test-Path -LiteralPath $parent)) {
            continue
        }
        $children = @(Get-ChildItem -LiteralPath $parent -ErrorAction SilentlyContinue)
        foreach ($child in $children) {
            try {
                Remove-Item -LiteralPath $child.PSPath -Recurse -Force -ErrorAction Stop
                $deleted = $deleted + 1
            }
            catch {
                [void]$errors.Add($child.PSPath + ': ' + $_.Exception.Message)
            }
        }
    }
    return [pscustomobject]@{
        Ok              = ($errors.Count -eq 0)
        BackupDirectory = $BackupDirectory
        DeletedKeys     = $deleted
        Error           = ($errors.ToArray() -join ' | ')
    }
}

function Get-HeliumDeletionPlan {
    param(
        [AllowEmptyString()][string]$QueryOutput,
        [Parameter(Mandatory = $true)][string]$HiveName
    )
    $keys = New-Object System.Collections.Generic.List[string]
    $values = New-Object System.Collections.Generic.List[object]
    $currentKey = ''
    $rootUsers = 'HKEY_USERS\' + $HiveName
    $rootHku = 'HKU\' + $HiveName
    foreach ($rawLine in ($QueryOutput -split "`n")) {
        $line = $rawLine.TrimEnd("`r")
        if ($line -match '^(HKEY_USERS\\|HKU\\)') {
            $currentKey = $line.Trim()
            if ($currentKey -eq $rootUsers -or $currentKey -eq $rootHku) {
                continue
            }
            $leaf = $currentKey.Split('\')[-1]
            if ($leaf -eq 'ApplicationView' -or $leaf -like 'iWindowPos*') {
                [void]$keys.Add($currentKey)
            }
            continue
        }
        if ([string]::IsNullOrEmpty($currentKey)) {
            continue
        }
        if ($line -match '^\s+(\S+)\s+REG_[A-Za-z0-9_]+') {
            $valueName = [string]$Matches[1]
            if ($valueName -notlike 'iWindowPos*') {
                continue
            }
            $covered = $false
            foreach ($key in $keys) {
                if ($currentKey -eq $key -or $currentKey.StartsWith($key + '\')) {
                    $covered = $true
                    break
                }
            }
            if (-not $covered) {
                [void]$values.Add([pscustomobject]@{
                        Key  = $currentKey
                        Name = $valueName
                    })
            }
        }
    }
    $orderedKeys = New-Object System.Collections.Generic.List[string]
    if ($keys.Count -gt 0) {
        foreach ($key in @($keys | Sort-Object { $_.Length } -Descending)) {
            if (-not [string]::IsNullOrEmpty([string]$key)) {
                [void]$orderedKeys.Add([string]$key)
            }
        }
    }
    return [pscustomobject]@{
        Keys   = $orderedKeys
        Values = $values
    }
}

function Invoke-LoadedHiveAction {
    param(
        [Parameter(Mandatory = $true)][string]$HiveFile,
        [Parameter(Mandatory = $true)][scriptblock]$Action
    )
    $hiveName = 'RWP' + [guid]::NewGuid().ToString('N')
    $loaded = $false
    $load = Invoke-RegCommand -Arguments @('load', "HKU\$hiveName", "$HiveFile")
    if ($load.ExitCode -ne 0) {
        $inUse = [string]$load.Output -match '(?i)being used by another process|used by another process|sharing violation|另一个进程|正由另一'
        return [pscustomobject]@{
            Loaded   = $false
            Cleaned  = $false
            Unloaded = $true
            InUse    = [bool]$inUse
            Failed   = (-not $inUse)
            Error    = [string]$load.Output
            HiveName = $hiveName
        }
    }
    $loaded = $true
    $actionOk = $true
    $cleaned = $false
    $actionError = $null
    $outcome = @{
        Unloaded    = $false
        UnloadError = $null
    }
    try {
        $actionResult = & $Action $hiveName
        $cleaned = [bool]$actionResult.Cleaned
        if (-not $actionResult.Ok) {
            $actionOk = $false
            $actionError = [string]$actionResult.Error
        }
    }
    catch {
        $actionOk = $false
        $actionError = $_.Exception.Message
    }
    finally {
        if ($loaded) {
            for ($try = 1; $try -le 5; $try++) {
                [gc]::Collect()
                [gc]::WaitForPendingFinalizers()
                Start-Sleep -Milliseconds (150 * $try)
                $unload = Invoke-RegCommand -Arguments @('unload', "HKU\$hiveName")
                if ($unload.ExitCode -eq 0) {
                    $outcome.Unloaded = $true
                    break
                }
                $outcome.UnloadError = [string]$unload.Output
            }
        }
    }
    $errorText = $actionError
    if (-not $outcome.Unloaded) {
        $errorText = 'unload failed for HKU\' + $hiveName + ': ' + [string]$outcome.UnloadError
        if (-not [string]::IsNullOrEmpty([string]$actionError)) {
            $errorText = $errorText + ' | ' + $actionError
        }
    }
    return [pscustomobject]@{
        Loaded   = $true
        Cleaned  = $cleaned
        Unloaded = [bool]$outcome.Unloaded
        InUse    = $false
        Failed   = ((-not $actionOk) -or (-not $outcome.Unloaded))
        Error    = $errorText
        HiveName = $hiveName
    }
}

function Clear-UwpWindowHives {
    $summary = [ordered]@{
        Attempted    = 0
        Loaded       = 0
        Cleaned      = 0
        Skipped      = 0
        SkippedInUse = 0
        Failed       = 0
        InUseNotes   = (New-Object System.Collections.Generic.List[string])
        FailureNotes = (New-Object System.Collections.Generic.List[string])
        StoppedNotes = (New-Object System.Collections.Generic.List[string])
    }
    $root = Join-Path $env:LocalAppData 'Packages'
    if ([string]::IsNullOrEmpty([string]$env:LocalAppData) -or -not (Test-Path -LiteralPath $root)) {
        return [pscustomobject]$summary
    }
    $blocked = $false
    $blockedReason = ''
    $packages = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)
    foreach ($pkg in $packages) {
        $settings = Join-Path (Join-Path $pkg.FullName 'Settings') 'settings.dat'
        $helium = Join-Path (Join-Path (Join-Path $pkg.FullName 'SystemAppData') 'Helium') 'User.dat'
        $files = New-Object System.Collections.Generic.List[object]
        if (Test-Path -LiteralPath $settings) {
            [void]$files.Add([pscustomobject]@{ Kind = 'settings'; Path = $settings })
        }
        if (Test-Path -LiteralPath $helium) {
            [void]$files.Add([pscustomobject]@{ Kind = 'helium'; Path = $helium })
        }
        if ($files.Count -eq 0) {
            continue
        }
        $summary.Attempted = $summary.Attempted + 1
        if ($blocked) {
            $summary.Failed = $summary.Failed + 1
            $summary.Skipped = $summary.Skipped + 1
            [void]$summary.StoppedNotes.Add($pkg.FullName + ' (' + $blockedReason + ')')
            continue
        }
        $anyLoaded = $false
        $anyCleaned = $false
        $anyInUse = $false
        $anyFailed = $false
        foreach ($file in $files) {
            if (Test-FileInUse -Path $file.Path) {
                $anyInUse = $true
                [void]$summary.InUseNotes.Add($file.Path)
                continue
            }
            if ($file.Kind -eq 'settings') {
                $action = {
                    param($hiveName)
                    $key = 'HKU\' + $hiveName + '\LocalState\ApplicationView'
                    $del = Invoke-RegCommand -Arguments @('delete', $key, '/f')
                    if ($del.ExitCode -eq 0) {
                        return [pscustomobject]@{ Ok = $true; Cleaned = $true; Error = $null }
                    }
                    $text = [string]$del.Output
                    if ($text -match '(?i)unable to find|cannot find|找不到|无法找到') {
                        return [pscustomobject]@{ Ok = $true; Cleaned = $false; Error = $null }
                    }
                    return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = $text }
                }
            }
            else {
                $action = {
                    param($hiveName)
                    $query = Invoke-RegCommand -Arguments @('query', ('HKU\' + $hiveName), '/s')
                    if ($query.ExitCode -ne 0) {
                        return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = [string]$query.Output }
                    }
                    $plan = Get-HeliumDeletionPlan -QueryOutput $query.Output -HiveName $hiveName
                    $didClean = $false
                    foreach ($value in $plan.Values) {
                        if ($null -eq $value -or [string]::IsNullOrEmpty([string]$value.Name)) {
                            continue
                        }
                        $del = Invoke-RegCommand -Arguments @('delete', [string]$value.Key, '/v', [string]$value.Name, '/f')
                        if ($del.ExitCode -ne 0) {
                            return [pscustomobject]@{ Ok = $false; Cleaned = $didClean; Error = [string]$del.Output }
                        }
                        $didClean = $true
                    }
                    foreach ($key in $plan.Keys) {
                        if ([string]::IsNullOrEmpty([string]$key)) {
                            continue
                        }
                        $del = Invoke-RegCommand -Arguments @('delete', [string]$key, '/f')
                        if ($del.ExitCode -ne 0) {
                            return [pscustomobject]@{ Ok = $false; Cleaned = $didClean; Error = [string]$del.Output }
                        }
                        $didClean = $true
                    }
                    return [pscustomobject]@{ Ok = $true; Cleaned = $didClean; Error = $null }
                }
            }
            $hiveResult = Invoke-LoadedHiveAction -HiveFile $file.Path -Action $action
            if ($hiveResult.Loaded) {
                $anyLoaded = $true
            }
            if ($hiveResult.Cleaned) {
                $anyCleaned = $true
            }
            if ($hiveResult.InUse) {
                $anyInUse = $true
                [void]$summary.InUseNotes.Add($file.Path + ' (' + $hiveResult.Error + ')')
            }
            elseif ($hiveResult.Failed) {
                $anyFailed = $true
                [void]$summary.FailureNotes.Add($file.Path + ': ' + $hiveResult.Error)
                if (-not $hiveResult.Unloaded) {
                    $blocked = $true
                    $blockedReason = 'HKU\' + $hiveResult.HiveName
                    break
                }
            }
        }
        if ($anyLoaded) { $summary.Loaded = $summary.Loaded + 1 }
        if ($anyCleaned) { $summary.Cleaned = $summary.Cleaned + 1 }
        if ($anyInUse) { $summary.SkippedInUse = $summary.SkippedInUse + 1 }
        if ($anyFailed) { $summary.Failed = $summary.Failed + 1 }
        if ($anyInUse -or $anyFailed) { $summary.Skipped = $summary.Skipped + 1 }
    }
    return [pscustomobject]$summary
}

function Clear-SessionViewCaches {
    $removed = 0
    $errors = New-Object System.Collections.Generic.List[string]
    $sessionRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\SessionInfo'
    if (Test-Path -LiteralPath $sessionRoot) {
        foreach ($session in @(Get-ChildItem -LiteralPath $sessionRoot -ErrorAction SilentlyContinue)) {
            $target = $session.PSPath.TrimEnd('\') + '\ApplicationViewManagement'
            if (Test-Path -LiteralPath $target) {
                try {
                    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
                    $removed = $removed + 1
                }
                catch {
                    [void]$errors.Add($target + ': ' + $_.Exception.Message)
                }
            }
        }
    }
    $sysRoot = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    if (Test-Path -LiteralPath $sysRoot) {
        $matches = @(Get-ChildItem -LiteralPath $sysRoot -Recurse -ErrorAction SilentlyContinue | Where-Object {
                $_.PSChildName -match 'PersistedPickerData|PSR'
            })
        foreach ($match in $matches) {
            try {
                Remove-Item -LiteralPath $match.PSPath -Recurse -Force -ErrorAction Stop
                $removed = $removed + 1
            }
            catch {
                [void]$errors.Add($match.PSPath + ': ' + $_.Exception.Message)
            }
        }
    }
    return [pscustomobject]@{
        Removed = $removed
        Errors  = $errors
    }
}

function Clear-WindowsTerminalWindowState {
    $packages = @(
        'Microsoft.WindowsTerminal_8wekyb3d8bbwe',
        'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe'
    )
    $settingsRules = @(
        @{ Name = 'initialPosition'; ParentPath = @() }
    )
    $stateRules = @(
        @{ Name = 'initialPosition'; ParentPath = @('persistedWindowLayouts') },
        @{ Name = 'initialSize'; ParentPath = @('persistedWindowLayouts') }
    )
    $results = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrEmpty([string]$env:LocalAppData)) {
        return @($results.ToArray())
    }
    foreach ($pkg in $packages) {
        $base = Join-Path $env:LocalAppData ('Packages\' + $pkg + '\LocalState')
        foreach ($entry in @(
                @{ Name = 'settings.json'; Rules = $settingsRules },
                @{ Name = 'state.json'; Rules = $stateRules },
                @{ Name = 'elevated-state.json'; Rules = $stateRules }
            )) {
            $path = Join-Path $base $entry.Name
            if (-not (Test-Path -LiteralPath $path)) {
                continue
            }
            [void]$results.Add((Edit-JsoncPropertiesFile -FilePath $path -Rules $entry.Rules))
        }
    }
    return @($results.ToArray())
}

function Clear-ChromiumWindowPlacement {
    $dirs = @(
        (Join-Path $env:LocalAppData 'Microsoft\Edge\User Data'),
        (Join-Path $env:LocalAppData 'Google\Chrome\User Data'),
        (Join-Path $env:LocalAppData 'BraveSoftware\Brave-Browser\User Data'),
        (Join-Path $env:LocalAppData 'Vivaldi\User Data'),
        (Join-Path $env:AppData 'Opera Software\Opera Stable'),
        (Join-Path $env:AppData 'Opera Software\Opera GX Stable')
    )
    $rules = @(
        @{ Name = 'window_placement'; ParentPath = @('browser') },
        @{ Name = 'window_placement_popup'; ParentPath = @('browser') },
        @{ Name = 'app_window_placement'; ParentPath = @('browser') }
    )
    $results = New-Object System.Collections.Generic.List[object]
    foreach ($base in $dirs) {
        if ([string]::IsNullOrEmpty([string]$base) -or -not (Test-Path -LiteralPath $base)) {
            continue
        }
        $files = @(Get-ChildItem -LiteralPath $base -Filter 'Preferences' -Recurse -Depth 2 -File -ErrorAction SilentlyContinue)
        foreach ($file in $files) {
            [void]$results.Add((Edit-JsoncPropertiesFile -FilePath $file.FullName -Rules $rules))
        }
    }
    return @($results.ToArray())
}

function Clear-VsCodeWindowState {
    $path = Join-Path $env:AppData 'Code\User\globalStorage\storage.json'
    $rules = @(
        @{ Name = 'windowsState'; ParentPath = @() }
    )
    if ([string]::IsNullOrEmpty([string]$env:AppData)) {
        return @()
    }
    return @(Edit-JsoncPropertiesFile -FilePath $path -Rules $rules)
}

function Clear-ElectronWindowStateFiles {
    $names = @('window-state.json', 'bounds-info.json', 'window-state-main.json', '.window-state.json')
    $deleted = New-Object System.Collections.Generic.List[string]
    $failures = New-Object System.Collections.Generic.List[object]
    foreach ($root in @($env:AppData, $env:LocalAppData)) {
        if ([string]::IsNullOrEmpty([string]$root) -or -not (Test-Path -LiteralPath $root)) {
            continue
        }
        $files = @(Get-ChildItem -LiteralPath $root -Recurse -Depth 3 -File -Force -ErrorAction SilentlyContinue | Where-Object {
                $names -contains $_.Name
            })
        foreach ($file in $files) {
            try {
                Backup-FileOnce -FilePath $file.FullName
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                [void]$deleted.Add($file.FullName)
            }
            catch {
                [void]$failures.Add([pscustomobject]@{
                        Path  = $file.FullName
                        Error = $_.Exception.Message
                    })
            }
        }
    }
    return [pscustomobject]@{
        Deleted  = $deleted
        Failures = $failures
    }
}

function Clear-QBittorrentGeometry {
    $path = Join-Path $env:AppData 'qBittorrent\qBittorrent.ini'
    if ([string]::IsNullOrEmpty([string]$env:AppData) -or -not (Test-Path -LiteralPath $path)) {
        return [pscustomobject]@{ Status = 'Missing'; Error = $null }
    }
    try {
        $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
        $filtered = @($lines | Where-Object { $_ -notmatch '^.*Geometry=.*$' })
        if ($filtered.Count -eq $lines.Count) {
            return [pscustomobject]@{ Status = 'Unchanged'; Error = $null }
        }
        Save-Utf8NoBomWithBackup -FilePath $path -Content ($filtered -join "`r`n")
        return [pscustomobject]@{ Status = 'Updated'; Error = $null }
    }
    catch {
        return [pscustomobject]@{ Status = 'Failed'; Error = $_.Exception.Message }
    }
}

if (-not $Force) {
    $warningParts = New-Object System.Collections.Generic.List[string]
    if ($OnlyUWP) {
        [void]$warningParts.Add([string]$Ui.WarnOnlyUwp)
    }
    elseif ($SkipThirdParty) {
        [void]$warningParts.Add([string]$Ui.WarnSkipThird)
    }
    else {
        [void]$warningParts.Add([string]$Ui.WarnFull)
    }
    if ([string]::IsNullOrEmpty([string]$env:WT_SESSION)) {
        [void]$warningParts.Add([string]$Ui.WarnWillCloseTerminal)
    }
    else {
        [void]$warningParts.Add([string]$Ui.WarnInsideTerminal)
    }
    [void]$warningParts.Add([string]$Ui.WarnSaveWork)
    Write-Warning ($warningParts.ToArray() -join ' ')
    $confirm = Read-Host $Ui.Prompt
    if ($confirm -notmatch '^[Yy]$') {
        Write-Host $Ui.Cancelled -ForegroundColor Gray
        exit 0
    }
}

$work = New-Object System.Collections.Generic.List[object]
$backupDir = $null
$autoRestart = $null
$manageExplorer = -not $OnlyUWP
$cleanThirdParty = (-not $OnlyUWP) -and (-not $SkipThirdParty)

Write-Host $Ui.BannerStart -ForegroundColor Cyan
try {
    Write-Host $Ui.StepProcesses -ForegroundColor Yellow
    if ($manageExplorer) {
        $autoRestart = Suspend-ExplorerAutoRestart
        if ($autoRestart.Changed) {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'AutoRestartDisabled' -Subject ''
        }
        if (-not $autoRestart.Ok) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'AutoRestartDisableFailed' -Subject ([string]$autoRestart.Error)
        }
    }

    $insideTerminal = -not [string]::IsNullOrEmpty([string]$env:WT_SESSION)
    $processNames = New-Object System.Collections.Generic.List[string]
    [void]$processNames.Add('WinStore.App')
    [void]$processNames.Add('ApplicationFrameHost')
    if ($insideTerminal) {
        Add-WorkItem -List $work -Status 'Skipped' -Code 'TerminalLeftOpen' -Subject ''
        Write-Warning $Ui.WarnInsideTerminal
    }
    else {
        [void]$processNames.Add('WindowsTerminal')
        [void]$processNames.Add('OpenConsole')
    }
    if ($cleanThirdParty) {
        foreach ($procName in @('msedge', 'chrome', 'brave', 'vivaldi', 'opera', 'Code', 'qbittorrent')) {
            [void]$processNames.Add($procName)
        }
    }
    $null = @(Stop-ImageNames -Names $processNames.ToArray())
    if ($processNames.Count -gt 0) {
        Start-Sleep -Seconds 1
    }
    $stillRunning = @(Get-RunningImageNames -Names $processNames.ToArray())
    if ($stillRunning.Count -gt 0) {
        Add-WorkItem -List $work -Status 'Failed' -Code 'ProcessesStillRunning' -Subject ($stillRunning -join ', ')
    }
    else {
        Add-WorkItem -List $work -Status 'Succeeded' -Code 'ProcessesStopRequested' -Subject (($processNames.ToArray()) -join ', ')
    }

    $explorerGone = $false
    if ($manageExplorer) {
        $explorerGone = [bool](Stop-ExplorerUntilGone)
    }

    Write-Host $Ui.StepShell -ForegroundColor Yellow
    if (-not $manageExplorer) {
        Write-Host $Ui.StepShellSkip -ForegroundColor DarkGray
        Add-WorkItem -List $work -Status 'Skipped' -Code 'ShellSkippedOnlyUwp' -Subject ''
    }
    else {
        if (Test-ProcessRunning -Name 'explorer') {
            $explorerGone = [bool](Stop-ExplorerUntilGone)
        }
        if (-not $explorerGone -or (Test-ProcessRunning -Name 'explorer')) {
            Write-Host $Ui.StepShellSkip -ForegroundColor DarkGray
            Add-WorkItem -List $work -Status 'Failed' -Code 'ExplorerStopFailed' -Subject ''
            Add-WorkItem -List $work -Status 'Failed' -Code 'ShellSkippedExplorer' -Subject ''
        }
        else {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'ExplorerStopped' -Subject ''
            try {
                if ([string]::IsNullOrEmpty([string]$backupDir)) {
                    $backupDir = New-TimestampedBackupDirectory -Root (Join-Path $PSScriptRoot 'backups')
                }
                $shell = Clear-ExplorerWindowRegistry -BackupDirectory $backupDir
                if ($shell.Ok) {
                    Add-WorkItem -List $work -Status 'Succeeded' -Code 'ShellCleanup' -Subject (New-Detail -Parts @([string]$shell.BackupDirectory, [string]$shell.DeletedKeys, [string]$shell.RemovedProperties))
                }
                else {
                    Add-WorkItem -List $work -Status 'Failed' -Code 'ShellCleanupFailed' -Subject ([string]$shell.Error)
                }
            }
            catch {
                Add-WorkItem -List $work -Status 'Failed' -Code 'ShellCleanupFailed' -Subject $_.Exception.Message
            }
        }
    }

    Write-Host $Ui.StepUwp -ForegroundColor Yellow
    try {
        $session = Clear-SessionViewCaches
        if ($session.Errors.Count -gt 0) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'SessionCachesFailed' -Subject (($session.Errors.ToArray()) -join ' | ')
        }
        else {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'SessionCaches' -Subject ([string]$session.Removed)
        }
    }
    catch {
        Add-WorkItem -List $work -Status 'Failed' -Code 'SessionCachesFailed' -Subject $_.Exception.Message
    }
    $uwpStill = @(Get-RunningImageNames -Names @('WinStore.App', 'ApplicationFrameHost'))
    if ($uwpStill.Count -gt 0) {
        Add-WorkItem -List $work -Status 'Failed' -Code 'UwpSkippedProcesses' -Subject ($uwpStill -join ', ')
    }
    else {
        try {
            $uwp = Clear-UwpWindowHives
            if ($uwp.Attempted -eq 0) {
                Add-WorkItem -List $work -Status 'Skipped' -Code 'UwpNone' -Subject ''
            }
            else {
                $uwpStatus = 'Succeeded'
                if ($uwp.Failed -gt 0) {
                    $uwpStatus = 'Failed'
                }
                elseif ($uwp.Skipped -gt 0) {
                    $uwpStatus = 'Skipped'
                }
                Add-WorkItem -List $work -Status $uwpStatus -Code 'UwpSummary' -Subject (New-Detail -Parts @(
                        [string]$uwp.Attempted,
                        [string]$uwp.Loaded,
                        [string]$uwp.Cleaned,
                        [string]$uwp.Skipped,
                        [string]$uwp.SkippedInUse,
                        [string]$uwp.Failed
                    ))
            }
            foreach ($note in @($uwp.InUseNotes)) {
                Add-WorkItem -List $work -Status 'Skipped' -Code 'UwpInUse' -Subject ([string]$note)
            }
            foreach ($note in @($uwp.FailureNotes)) {
                Add-WorkItem -List $work -Status 'Failed' -Code 'UwpDetail' -Subject ([string]$note)
            }
            foreach ($note in @($uwp.StoppedNotes)) {
                Add-WorkItem -List $work -Status 'Failed' -Code 'UwpStopped' -Subject ([string]$note)
            }
        }
        catch {
            Add-WorkItem -List $work -Status 'Failed' -Code 'UwpDetail' -Subject $_.Exception.Message
        }
    }
    if ($insideTerminal) {
        Add-WorkItem -List $work -Status 'Skipped' -Code 'WtSkippedLive' -Subject ''
    }
    else {
        $wtStill = @(Get-RunningImageNames -Names @('WindowsTerminal', 'OpenConsole'))
        if ($wtStill.Count -gt 0) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'WtSkippedProcesses' -Subject ($wtStill -join ', ')
        }
        else {
            try {
                $wtResults = @(Clear-WindowsTerminalWindowState)
                Add-FileEditResults -List $work -SummaryCode 'WtSummary' -NoneCode 'WtNone' -UnsafeCode 'WtUnsafe' -FailedCode 'WtFailed' -Results $wtResults
            }
            catch {
                Add-WorkItem -List $work -Status 'Failed' -Code 'WtFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
            }
        }
    }

    if ($OnlyUWP) {
        Write-Host $Ui.StepDisplaySkip -ForegroundColor DarkGray
        Add-WorkItem -List $work -Status 'Skipped' -Code 'DisplaySkippedOnlyUwp' -Subject ''
    }
    elseif (-not $ResetDisplayTopology) {
        Write-Host $Ui.StepDisplaySkip -ForegroundColor DarkGray
        Add-WorkItem -List $work -Status 'Skipped' -Code 'DisplaySkippedNotRequested' -Subject ''
    }
    else {
        Write-Host $Ui.StepDisplay -ForegroundColor Yellow
        try {
            if ([string]::IsNullOrEmpty([string]$backupDir)) {
                $backupDir = New-TimestampedBackupDirectory -Root (Join-Path $PSScriptRoot 'backups')
            }
            $display = Clear-DisplayTopology -BackupDirectory $backupDir
            if ($display.Ok) {
                Add-WorkItem -List $work -Status 'Succeeded' -Code 'DisplayCleanup' -Subject (New-Detail -Parts @([string]$display.BackupDirectory, [string]$display.DeletedKeys))
            }
            else {
                Add-WorkItem -List $work -Status 'Failed' -Code 'DisplayCleanupFailed' -Subject ([string]$display.Error)
            }
        }
        catch {
            Add-WorkItem -List $work -Status 'Failed' -Code 'DisplayCleanupFailed' -Subject $_.Exception.Message
        }
    }

    if (-not $cleanThirdParty) {
        Write-Host $Ui.StepThirdSkip -ForegroundColor DarkGray
        if ($OnlyUWP) {
            Add-WorkItem -List $work -Status 'Skipped' -Code 'ThirdSkippedOnlyUwp' -Subject ''
        }
        else {
            Add-WorkItem -List $work -Status 'Skipped' -Code 'ThirdSkippedFlag' -Subject ''
        }
    }
    else {
        Write-Host $Ui.StepThird -ForegroundColor Yellow
        $chromiumStill = @(Get-RunningImageNames -Names @('msedge', 'chrome', 'brave', 'vivaldi', 'opera'))
        if ($chromiumStill.Count -gt 0) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'ChromiumSkippedProcesses' -Subject ($chromiumStill -join ', ')
        }
        else {
            try {
                $browserResults = @(Clear-ChromiumWindowPlacement)
                Add-FileEditResults -List $work -SummaryCode 'ChromiumSummary' -NoneCode 'ChromiumNone' -UnsafeCode 'ChromiumUnsafe' -FailedCode 'ChromiumFailed' -Results $browserResults
            }
            catch {
                Add-WorkItem -List $work -Status 'Failed' -Code 'ChromiumFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
            }
        }
        $vsStill = @(Get-RunningImageNames -Names @('Code'))
        if ($vsStill.Count -gt 0) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'VsCodeSkippedProcesses' -Subject ($vsStill -join ', ')
        }
        else {
            try {
                $vsResults = @(Clear-VsCodeWindowState)
                Add-FileEditResults -List $work -SummaryCode 'VsCodeSummary' -NoneCode 'VsCodeNone' -UnsafeCode 'VsCodeUnsafe' -FailedCode 'VsCodeFailed' -Results $vsResults
            }
            catch {
                Add-WorkItem -List $work -Status 'Failed' -Code 'VsCodeFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
            }
        }
        try {
            $electron = Clear-ElectronWindowStateFiles
            if ($electron.Deleted.Count -eq 0 -and $electron.Failures.Count -eq 0) {
                Add-WorkItem -List $work -Status 'Skipped' -Code 'ElectronNone' -Subject ''
            }
            elseif ($electron.Deleted.Count -gt 0) {
                Add-WorkItem -List $work -Status 'Succeeded' -Code 'ElectronSummary' -Subject ([string]$electron.Deleted.Count)
            }
            foreach ($failure in $electron.Failures) {
                Add-WorkItem -List $work -Status 'Failed' -Code 'ElectronFailed' -Subject (New-Detail -Parts @([string]$failure.Path, [string]$failure.Error))
            }
        }
        catch {
            Add-WorkItem -List $work -Status 'Failed' -Code 'ElectronFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
        }
        $qbStill = @(Get-RunningImageNames -Names @('qbittorrent'))
        if ($qbStill.Count -gt 0) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'QbSkippedProcesses' -Subject ($qbStill -join ', ')
        }
        else {
            try {
                $qb = Clear-QBittorrentGeometry
                if ($qb.Status -eq 'Updated') {
                    Add-WorkItem -List $work -Status 'Succeeded' -Code 'QbUpdated' -Subject ''
                }
                elseif ($qb.Status -eq 'Unchanged') {
                    Add-WorkItem -List $work -Status 'Succeeded' -Code 'QbUnchanged' -Subject ''
                }
                elseif ($qb.Status -eq 'Missing') {
                    Add-WorkItem -List $work -Status 'Skipped' -Code 'QbNone' -Subject ''
                }
                else {
                    Add-WorkItem -List $work -Status 'Failed' -Code 'QbFailed' -Subject ([string]$qb.Error)
                }
            }
            catch {
                Add-WorkItem -List $work -Status 'Failed' -Code 'QbFailed' -Subject $_.Exception.Message
            }
        }
    }
}
catch {
    Add-WorkItem -List $work -Status 'Failed' -Code 'Unexpected' -Subject $_.Exception.Message
}
finally {
    if ($manageExplorer) {
        Write-Host $Ui.StepShellRestore -ForegroundColor Yellow
    }
    else {
        Write-Host $Ui.StepShellLeft -ForegroundColor DarkGray
    }
    if ($null -ne $autoRestart -and $autoRestart.Changed) {
        $restored = Resume-ExplorerAutoRestart -State $autoRestart
        if ($restored.Ok) {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'AutoRestartRestored' -Subject ''
        }
        else {
            $detail = New-Detail -Parts @([string]$restored.Error, [string]$autoRestart.HadValue, [string]$autoRestart.Kind, [string]$autoRestart.Value)
            Add-WorkItem -List $work -Status 'Failed' -Code 'AutoRestartRestoreFailed' -Subject $detail
        }
    }
    if ($manageExplorer) {
        $started = Start-ExplorerIfNotRunning
        if (-not [string]::IsNullOrEmpty([string]$started.Error)) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'ExplorerRestartFailed' -Subject ([string]$started.Error)
        }
        elseif ($started.Started) {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'ExplorerRestarted' -Subject ''
        }
        else {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'ExplorerAlreadyRunning' -Subject ''
        }
    }
}

Write-Host ''
$succeededCount = @($work | Where-Object { $_.Status -eq 'Succeeded' }).Count
$skippedCount = @($work | Where-Object { $_.Status -eq 'Skipped' }).Count
$failedCount = @($work | Where-Object { $_.Status -eq 'Failed' }).Count
foreach ($item in $work) {
    $color = 'Yellow'
    if ($item.Status -eq 'Succeeded') { $color = 'Green' }
    elseif ($item.Status -eq 'Skipped') { $color = 'DarkGray' }
    elseif ($item.Status -eq 'Failed') { $color = 'Red' }
    Write-Host (Format-WorkLine -Item $item) -ForegroundColor $color
}
$summaryText = [string]$Ui.Summary
$summaryText = $summaryText.Replace('{s}', [string]$succeededCount).Replace('{k}', [string]$skippedCount).Replace('{f}', [string]$failedCount)
Write-Host $summaryText -ForegroundColor Cyan
if ($failedCount -gt 0) {
    Write-Host $Ui.FinishedFailures -ForegroundColor Red
    exit 1
}
if ($skippedCount -gt 0) {
    Write-Host $Ui.FinishedSkips -ForegroundColor Yellow
    exit 0
}
Write-Host $Ui.FinishedOk -ForegroundColor Green
exit 0
# SHARED-REGION-END
