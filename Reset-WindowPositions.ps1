#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Resets saved window positions and sizes for Windows native components and major desktop applications.
.DESCRIPTION
    Cleans Win32 ShellBags (after a registry export), UWP settings.dat ApplicationView keys, and
    conservative window keys in Helium User.dat hives. Optionally resets GraphicsDrivers topology
    caches. Surgically removes window-placement properties from Chromium, VS Code, and Windows
    Terminal JSON/JSONC files without reserializing them.
.PARAMETER Force
    Skips the interactive confirmation prompt.
.PARAMETER SkipThirdParty
    Does not close or edit browsers, VS Code, Electron window-state files, or qBittorrent.
.PARAMETER OnlyUWP
    Cleans UWP hives, session view caches, and Windows Terminal state only.
    Does not stop or restart Explorer, and does not edit ShellBags, display topology, or third-party apps.
.PARAMETER ResetDisplayTopology
    Opt-in. Exports and then deletes GraphicsDrivers Configuration, Connectivity, and ScaleFactors
    subkeys. Does not run unless this switch is present, and does not run together with -OnlyUWP.
.EXAMPLE
    .\Reset-WindowPositions.ps1
.EXAMPLE
    .\Reset-WindowPositions.ps1 -Force -SkipThirdParty
.EXAMPLE
    .\Reset-WindowPositions.ps1 -ResetDisplayTopology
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
    BannerStart                 = '=== Starting window position reset ==='
    Cancelled                   = 'Operation cancelled.'
    Prompt                      = 'Do you want to continue? (Y/N)'
    WarnFull                    = 'This will close File Explorer, Microsoft Store (WinStore.App), ApplicationFrameHost, Microsoft Edge, Google Chrome, Brave, Vivaldi, Opera, VS Code, and qBittorrent.'
    WarnSkipThird               = 'This will close File Explorer, Microsoft Store (WinStore.App), and ApplicationFrameHost. Browsers, VS Code, and qBittorrent will stay open.'
    WarnOnlyUwp                 = 'This will close Microsoft Store (WinStore.App) and ApplicationFrameHost if they are running. File Explorer, browsers, VS Code, and qBittorrent will stay open.'
    WarnWillCloseTerminal       = 'Windows Terminal and OpenConsole will be closed if they are running.'
    WarnInsideTerminal          = 'This session is running inside Windows Terminal, so Windows Terminal and OpenConsole will not be closed, and Terminal state files will not be edited while Terminal remains live.'
    WarnSaveWork                = 'Save all unsaved work first.'
    StepProcesses               = '[1/6] Stopping target processes...'
    StepShell                   = '[2/6] Cleaning File Explorer, ShellBags, and legacy Win32 window streams...'
    StepShellSkip               = '[2/6] Skipped Win32 and ShellBags cleanup.'
    StepUwp                     = '[3/6] Cleaning UWP hives, session view caches, and Windows Terminal window state...'
    StepDisplay                 = '[4/6] Resetting multi-monitor connectivity and DPI scale-factor caches...'
    StepDisplaySkip             = '[4/6] Skipped multi-monitor topology cleanup.'
    StepThird                   = '[5/6] Cleaning window coordinates for browsers, VS Code, Electron apps, and qBittorrent...'
    StepThirdSkip               = '[5/6] Skipped third-party desktop app cleanup.'
    StepShellRestore            = '[6/6] Restoring the desktop shell...'
    StepShellLeft               = '[6/6] File Explorer was left running.'
    StatusSucceeded             = 'succeeded'
    StatusSkipped               = 'skipped'
    StatusFailed                = 'failed'
    Summary                     = 'Summary: succeeded {s}, skipped {k}, failed {f}.'
    FinishedFailures            = 'Finished with failures. Review the summary above. If Explorer was stopped, shell restore was still attempted.'
    FinishedSkips               = 'Finished with one or more skipped steps and no failures. Review the summary above before assuming every cache was reset.'
    FinishedOk                  = 'Finished. Requested cleanup completed with no skipped steps and no failures. Signing out or rebooting is still recommended to clear the Desktop Window Manager cache.'
    AutoRestartDisabled         = 'Winlogon AutoRestartShell was set to 0 for the duration of cleanup.'
    AutoRestartDisableFailed    = 'Could not disable Winlogon AutoRestartShell: {0}'
    AutoRestartRestored         = 'Winlogon AutoRestartShell was restored to its previous value.'
    AutoRestartRestoreFailed    = 'Could not restore Winlogon AutoRestartShell. Error: {0}. Previous value existed: {1}. Kind: {2}. Value: {3}. Restore HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\AutoRestartShell manually.'
    ProcessesStopRequested      = 'Stop was requested for: {0}'
    ProcessesStillRunning       = 'These processes were still running after the stop request: {0}'
    TerminalLeftOpen            = 'Windows Terminal was left open because WT_SESSION is set. Terminal state files will not be edited while Terminal remains live.'
    ExplorerStopped             = 'Explorer was stopped and was still stopped when cleanup of its registry keys began.'
    ExplorerStopFailed          = 'Explorer was still running after repeated stop attempts.'
    ExplorerRestarted           = 'Explorer was not running, so it was started.'
    ExplorerAlreadyRunning      = 'Explorer was already running, so another instance was not started.'
    ExplorerRestartFailed       = 'Could not start Explorer: {0}'
    ShellCleanup                = 'Explorer window state was exported and cleaned. Backup folder: {0}. Keys deleted: {1}. Properties removed: {2}.'
    ShellCleanupFailed          = 'Explorer window state cleanup failed: {0}'
    ShellSkippedOnlyUwp         = 'Win32 and ShellBags cleanup was skipped because -OnlyUWP was set.'
    ShellSkippedExplorer        = 'ShellBags and Streams were not deleted because Explorer was still running.'
    SessionCaches               = 'Session and AppModel view-cache entries removed: {0}'
    SessionCachesFailed         = 'Session or AppModel view-cache cleanup failed: {0}'
    UwpSummary                  = 'UWP packages attempted {0}, loaded {1}, cleaned {2}, skipped {3} (in use {4}, failed {5}).'
    UwpNone                     = 'No UWP settings.dat or Helium User.dat hives were found.'
    UwpInUse                    = 'UWP hive skipped because the file is in use: {0}'
    UwpDetail                   = 'UWP hive error: {0}'
    UwpStopped                  = 'Stopped loading further UWP hives because a hive stayed mounted: {0}'
    UwpSkippedProcesses         = 'UWP hive cleanup was skipped because these processes are still running: {0}'
    WtSummary                   = 'Windows Terminal files updated: {0}. Unchanged: {1}.'
    WtNone                      = 'No Windows Terminal stable or preview LocalState files were found.'
    WtUnsafe                    = 'Skipped a Windows Terminal file because it could not be edited safely: {0} ({1})'
    WtFailed                    = 'Failed to update a Windows Terminal file: {0} ({1})'
    WtSkippedLive               = 'Windows Terminal state files were not edited because this session is running inside Windows Terminal (WT_SESSION). Run from conhost or powershell.exe after closing Terminal, or stop Terminal first.'
    WtSkippedProcesses          = 'Windows Terminal state cleanup was skipped because these processes are still running: {0}'
    DisplayCleanup              = 'Display topology caches were exported and cleaned. Backup folder: {0}. Subkeys deleted: {1}.'
    DisplayCleanupFailed        = 'Display topology cleanup failed: {0}'
    DisplaySkippedNotRequested  = 'Display topology was not changed. Pass -ResetDisplayTopology to export and clear GraphicsDrivers Configuration, Connectivity, and ScaleFactors.'
    DisplaySkippedOnlyUwp       = 'Display topology was not changed because -OnlyUWP was set.'
    ThirdSkippedOnlyUwp         = 'Third-party app cleanup was skipped because -OnlyUWP was set.'
    ThirdSkippedFlag            = 'Third-party app cleanup was skipped because -SkipThirdParty was set.'
    ChromiumSummary             = 'Chromium and Opera preference files updated: {0}. Unchanged: {1}.'
    ChromiumNone                = 'No Chromium or Opera preference files were found.'
    ChromiumUnsafe              = 'Skipped Chromium or Opera preferences because the file could not be edited safely: {0} ({1})'
    ChromiumFailed              = 'Failed to update Chromium or Opera preferences: {0} ({1})'
    ChromiumSkippedProcesses    = 'Chromium and Opera preference cleanup was skipped because these processes are still running: {0}'
    VsCodeSummary               = 'VS Code storage.json updated: {0}. Unchanged: {1}.'
    VsCodeNone                  = 'VS Code storage.json was not found.'
    VsCodeUnsafe                = 'Skipped VS Code storage.json because it could not be edited safely: {0} ({1})'
    VsCodeFailed                = 'Failed to update VS Code storage.json: {0} ({1})'
    VsCodeSkippedProcesses      = 'VS Code storage.json cleanup was skipped because these processes are still running: {0}'
    ElectronSummary             = 'Electron window-state files backed up (only if .bak did not already exist) and deleted: {0}'
    ElectronNone                = 'No Electron window-state files were found.'
    ElectronFailed              = 'Failed to back up or delete an Electron window-state file: {0} ({1})'
    QbUpdated                   = 'qBittorrent Geometry lines were removed. A .bak file was created only if one did not already exist.'
    QbUnchanged                 = 'qBittorrent.ini had no Geometry lines to remove.'
    QbNone                      = 'qBittorrent.ini was not found.'
    QbFailed                    = 'Failed to update qBittorrent.ini: {0}'
    QbSkippedProcesses          = 'qBittorrent Geometry cleanup was skipped because these processes are still running: {0}'
    Unexpected                  = 'Unexpected error: {0}'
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
