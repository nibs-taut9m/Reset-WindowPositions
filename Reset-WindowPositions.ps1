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
    WarnInsideTerminal          = 'This session is running inside Windows Terminal, so Windows Terminal and OpenConsole will not be closed. Open Terminal windows may write window state back when they exit.'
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
    FinishedSkips               = 'Finished with one or more skipped steps and no failures. Review the summary above before assuming every cache was reset. Signing out or rebooting is still recommended to clear the Desktop Window Manager cache.'
    FinishedOk                  = 'Finished. Requested cleanup completed with no skipped steps and no failures. Signing out or rebooting is still recommended to clear the Desktop Window Manager cache.'
    AutoRestartDisabled         = 'Winlogon AutoRestartShell was set to 0 for the duration of cleanup.'
    AutoRestartDisableFailed    = 'Could not disable Winlogon AutoRestartShell: {0}'
    AutoRestartRestored         = 'Winlogon AutoRestartShell was restored to its previous value.'
    AutoRestartRestoreFailed    = 'Could not restore Winlogon AutoRestartShell. Error: {0}. Previous value existed: {1}. Kind: {2}. Value: {3}. Restore HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\AutoRestartShell manually.'
    ProcessesStopRequested      = 'Stop was requested for: {0}'
    ProcessesStillRunning       = 'These processes were still running after the stop request: {0}'
    TerminalLeftOpen            = 'Windows Terminal was left open because WT_SESSION is set. Open Terminal windows may write window state back when they exit.'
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
    WtSummary                   = 'Windows Terminal files updated: {0}. Unchanged: {1}.'
    WtNone                      = 'No Windows Terminal stable or preview LocalState files were found.'
    WtUnsafe                    = 'Skipped a Windows Terminal file because it could not be edited safely: {0} ({1})'
    WtFailed                    = 'Failed to update a Windows Terminal file: {0} ({1})'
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
    VsCodeSummary               = 'VS Code storage.json updated: {0}. Unchanged: {1}.'
    VsCodeNone                  = 'VS Code storage.json was not found.'
    VsCodeUnsafe                = 'Skipped VS Code storage.json because it could not be edited safely: {0} ({1})'
    VsCodeFailed                = 'Failed to update VS Code storage.json: {0} ({1})'
    ElectronSummary             = 'Electron window-state files backed up (only if .bak did not already exist) and deleted: {0}'
    ElectronNone                = 'No Electron window-state files were found.'
    ElectronFailed              = 'Failed to back up or delete an Electron window-state file: {0} ({1})'
    QbUpdated                   = 'qBittorrent Geometry lines were removed. A .bak file was created only if one did not already exist.'
    QbUnchanged                 = 'qBittorrent.ini had no Geometry lines to remove.'
    QbNone                      = 'qBittorrent.ini was not found.'
    QbFailed                    = 'Failed to update qBittorrent.ini: {0}'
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

function Format-SingleLineText {
    param([AllowEmptyString()][string]$Text)
    return (([string]$Text -replace '[\r\n]+', ' ').Trim())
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
    $rawSubject = [string]$Item.Subject
    $parts = $rawSubject.Split([char]0x1E)
    $text = [regex]::Replace($template, '\{(\d+)\}', {
            param($m)
            $idx = [int]$m.Groups[1].Value
            if ($idx -lt $parts.Count) {
                return [string]$parts[$idx]
            }
            return $m.Value
        })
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
            if ($escape -ceq '"') { [void]$sb.Append('"') }
            elseif ($escape -ceq '\') { [void]$sb.Append('\') }
            elseif ($escape -ceq '/') { [void]$sb.Append('/') }
            elseif ($escape -ceq 'b') { [void]$sb.Append([char]8) }
            elseif ($escape -ceq 'f') { [void]$sb.Append([char]12) }
            elseif ($escape -ceq 'n') { [void]$sb.Append([char]10) }
            elseif ($escape -ceq 'r') { [void]$sb.Append([char]13) }
            elseif ($escape -ceq 't') { [void]$sb.Append([char]9) }
            elseif ($escape -ceq 'u') {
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
        if ($State.i -ge $State.n -or $State.text[$State.i] -cne $Word[$index]) {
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
    if ($c -ceq 't') {
        Read-JsoncLiteral -State $State -Word 'true'
        return
    }
    if ($c -ceq 'f') {
        Read-JsoncLiteral -State $State -Word 'false'
        return
    }
    if ($c -ceq 'n') {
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
        elseif ($rule -is [string]) {
            $name = [string]$rule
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

function Initialize-JsoncEditorType {
    if ($null -ne ('ResetWindowPositions.JsoncEditor' -as [type])) {
        return $true
    }
    $source = @'
using System;
using System.Collections.Generic;
using System.Text;

namespace ResetWindowPositions
{
    public sealed class JsoncRule
    {
        public string Name;
        public string[] ParentPath;
    }

    public sealed class JsoncEditResult
    {
        public bool Ok;
        public bool Changed;
        public string Text;
        public string Error;
    }

    public static class JsoncEditor
    {
        private const int MaxDepth = 512;

        private sealed class State
        {
            public string Text;
            public int Length;
            public int Index;
            public JsoncRule[] Rules;
            public bool HasMatch;
            public int KeyStart;
            public int ValueEnd;
            public int CommaPos;
        }

        private static bool IsAt(State s, char c)
        {
            return s.Index < s.Length && s.Text[s.Index] == c;
        }

        private static void SkipTrivia(State s)
        {
            while (s.Index < s.Length)
            {
                char c = s.Text[s.Index];
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\uFEFF')
                {
                    s.Index++;
                    continue;
                }
                if (c == '/')
                {
                    if (s.Index + 1 >= s.Length)
                    {
                        throw new FormatException("Unexpected '/' at index " + s.Index);
                    }
                    char next = s.Text[s.Index + 1];
                    if (next == '/')
                    {
                        s.Index += 2;
                        while (s.Index < s.Length && s.Text[s.Index] != '\n')
                        {
                            s.Index++;
                        }
                        continue;
                    }
                    if (next == '*')
                    {
                        s.Index += 2;
                        bool closed = false;
                        while (s.Index < s.Length)
                        {
                            if (s.Text[s.Index] == '*' && s.Index + 1 < s.Length && s.Text[s.Index + 1] == '/')
                            {
                                s.Index += 2;
                                closed = true;
                                break;
                            }
                            s.Index++;
                        }
                        if (!closed)
                        {
                            throw new FormatException("Unterminated block comment at index " + s.Index);
                        }
                        continue;
                    }
                    throw new FormatException("Unexpected '/' at index " + s.Index);
                }
                break;
            }
        }

        private static bool IsHexDigit(char c)
        {
            return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        }

        private static int HexValue(char c)
        {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
            return 10 + (c - 'A');
        }

        private static string ReadString(State s, bool capture)
        {
            if (!IsAt(s, '"'))
            {
                throw new FormatException("Expected a string at index " + s.Index);
            }
            s.Index++;
            int start = s.Index;
            StringBuilder sb = null;
            while (s.Index < s.Length)
            {
                char c = s.Text[s.Index];
                if (c == '"')
                {
                    int end = s.Index;
                    s.Index++;
                    if (!capture)
                    {
                        return null;
                    }
                    if (sb != null)
                    {
                        return sb.ToString();
                    }
                    return s.Text.Substring(start, end - start);
                }
                if (c == '\\')
                {
                    if (capture && sb == null)
                    {
                        sb = new StringBuilder(s.Index - start + 16);
                        if (s.Index > start)
                        {
                            sb.Append(s.Text, start, s.Index - start);
                        }
                    }
                    s.Index++;
                    if (s.Index >= s.Length)
                    {
                        throw new FormatException("Unterminated escape at index " + s.Index);
                    }
                    char esc = s.Text[s.Index];
                    if (esc == '"') { if (sb != null) sb.Append('"'); }
                    else if (esc == '\\') { if (sb != null) sb.Append('\\'); }
                    else if (esc == '/') { if (sb != null) sb.Append('/'); }
                    else if (esc == 'b') { if (sb != null) sb.Append('\b'); }
                    else if (esc == 'f') { if (sb != null) sb.Append('\f'); }
                    else if (esc == 'n') { if (sb != null) sb.Append('\n'); }
                    else if (esc == 'r') { if (sb != null) sb.Append('\r'); }
                    else if (esc == 't') { if (sb != null) sb.Append('\t'); }
                    else if (esc == 'u')
                    {
                        if (s.Index + 4 >= s.Length)
                        {
                            throw new FormatException("Bad unicode escape at index " + s.Index);
                        }
                        char h1 = s.Text[s.Index + 1];
                        char h2 = s.Text[s.Index + 2];
                        char h3 = s.Text[s.Index + 3];
                        char h4 = s.Text[s.Index + 4];
                        if (!IsHexDigit(h1) || !IsHexDigit(h2) || !IsHexDigit(h3) || !IsHexDigit(h4))
                        {
                            throw new FormatException("Bad unicode escape at index " + s.Index);
                        }
                        if (sb != null)
                        {
                            int code = (HexValue(h1) << 12) | (HexValue(h2) << 8) | (HexValue(h3) << 4) | HexValue(h4);
                            sb.Append((char)code);
                        }
                        s.Index += 4;
                    }
                    else
                    {
                        throw new FormatException("Bad escape at index " + s.Index);
                    }
                    s.Index++;
                    continue;
                }
                if ((int)c < 32)
                {
                    throw new FormatException("Unescaped control character at index " + s.Index);
                }
                if (sb != null)
                {
                    sb.Append(c);
                }
                s.Index++;
            }
            throw new FormatException("Unterminated string at index " + s.Index);
        }

        private static void ReadLiteral(State s, string word)
        {
            for (int k = 0; k < word.Length; k++)
            {
                if (s.Index >= s.Length || s.Text[s.Index] != word[k])
                {
                    throw new FormatException("Invalid literal at index " + s.Index);
                }
                s.Index++;
            }
        }

        private static void ReadNumber(State s)
        {
            if (s.Index >= s.Length)
            {
                throw new FormatException("Unexpected end of JSON at index " + s.Index);
            }
            if (s.Text[s.Index] == '-')
            {
                s.Index++;
            }
            if (s.Index >= s.Length || s.Text[s.Index] < '0' || s.Text[s.Index] > '9')
            {
                throw new FormatException("Invalid number at index " + s.Index);
            }
            if (s.Text[s.Index] == '0')
            {
                s.Index++;
            }
            else
            {
                while (s.Index < s.Length && s.Text[s.Index] >= '0' && s.Text[s.Index] <= '9')
                {
                    s.Index++;
                }
            }
            if (s.Index < s.Length && s.Text[s.Index] == '.')
            {
                s.Index++;
                int digits = 0;
                while (s.Index < s.Length && s.Text[s.Index] >= '0' && s.Text[s.Index] <= '9')
                {
                    s.Index++;
                    digits++;
                }
                if (digits == 0)
                {
                    throw new FormatException("Invalid number at index " + s.Index);
                }
            }
            if (s.Index < s.Length && (s.Text[s.Index] == 'e' || s.Text[s.Index] == 'E'))
            {
                s.Index++;
                if (s.Index < s.Length && (s.Text[s.Index] == '+' || s.Text[s.Index] == '-'))
                {
                    s.Index++;
                }
                int digits = 0;
                while (s.Index < s.Length && s.Text[s.Index] >= '0' && s.Text[s.Index] <= '9')
                {
                    s.Index++;
                    digits++;
                }
                if (digits == 0)
                {
                    throw new FormatException("Invalid number at index " + s.Index);
                }
            }
        }

        private static bool PathMatches(string[] rulePath, List<string> currentPath)
        {
            int leftCount = rulePath == null ? 0 : rulePath.Length;
            int rightCount = currentPath == null ? 0 : currentPath.Count;
            if (leftCount != rightCount)
            {
                return false;
            }
            for (int k = 0; k < leftCount; k++)
            {
                if (!string.Equals(rulePath[k], currentPath[k], StringComparison.Ordinal))
                {
                    return false;
                }
            }
            return true;
        }

        private static void ReadValue(State s, List<string> path, int depth)
        {
            if (depth > MaxDepth)
            {
                throw new FormatException("JSON nesting depth exceeded at index " + s.Index);
            }
            SkipTrivia(s);
            if (s.Index >= s.Length)
            {
                throw new FormatException("Unexpected end of JSON at index " + s.Index);
            }
            char c = s.Text[s.Index];
            if (c == '{') { ReadObject(s, path, depth + 1); return; }
            if (c == '[') { ReadArray(s, path, depth + 1); return; }
            if (c == '"') { ReadString(s, false); return; }
            if (c == 't') { ReadLiteral(s, "true"); return; }
            if (c == 'f') { ReadLiteral(s, "false"); return; }
            if (c == 'n') { ReadLiteral(s, "null"); return; }
            if (c == '-' || (c >= '0' && c <= '9')) { ReadNumber(s); return; }
            throw new FormatException("Unexpected character at index " + s.Index);
        }

        private static void ReadArray(State s, List<string> path, int depth)
        {
            if (!IsAt(s, '['))
            {
                throw new FormatException("Expected '[' at index " + s.Index);
            }
            s.Index++;
            SkipTrivia(s);
            if (IsAt(s, ']'))
            {
                s.Index++;
                return;
            }
            while (true)
            {
                ReadValue(s, path, depth);
                SkipTrivia(s);
                if (IsAt(s, ','))
                {
                    s.Index++;
                    SkipTrivia(s);
                    if (IsAt(s, ']'))
                    {
                        s.Index++;
                        return;
                    }
                    continue;
                }
                if (IsAt(s, ']'))
                {
                    s.Index++;
                    return;
                }
                throw new FormatException("Expected ',' or ']' at index " + s.Index);
            }
        }

        private static void ReadObject(State s, List<string> path, int depth)
        {
            if (!IsAt(s, '{'))
            {
                throw new FormatException("Expected '{' at index " + s.Index);
            }
            s.Index++;
            SkipTrivia(s);
            if (IsAt(s, '}'))
            {
                s.Index++;
                return;
            }
            int pendingComma = -1;
            while (true)
            {
                SkipTrivia(s);
                if (!IsAt(s, '"'))
                {
                    throw new FormatException("Expected a property name at index " + s.Index);
                }
                int keyStart = s.Index;
                string key = ReadString(s, true);
                SkipTrivia(s);
                if (!IsAt(s, ':'))
                {
                    throw new FormatException("Expected ':' at index " + s.Index);
                }
                s.Index++;
                path.Add(key);
                ReadValue(s, path, depth);
                path.RemoveAt(path.Count - 1);
                int valueEnd = s.Index;
                SkipTrivia(s);
                int trailingComma = -1;
                if (IsAt(s, ','))
                {
                    trailingComma = s.Index;
                    s.Index++;
                }
                SkipTrivia(s);
                bool atEnd = s.Index >= s.Length || IsAt(s, '}');
                if (!s.HasMatch)
                {
                    bool matched = false;
                    for (int r = 0; r < s.Rules.Length; r++)
                    {
                        JsoncRule rule = s.Rules[r];
                        if (!string.Equals(rule.Name, key, StringComparison.Ordinal))
                        {
                            continue;
                        }
                        if (PathMatches(rule.ParentPath, path))
                        {
                            matched = true;
                            break;
                        }
                    }
                    if (matched)
                    {
                        int commaPos = -1;
                        if (trailingComma >= 0 && !atEnd)
                        {
                            commaPos = trailingComma;
                        }
                        else if (pendingComma >= 0)
                        {
                            commaPos = pendingComma;
                        }
                        else if (trailingComma >= 0)
                        {
                            commaPos = trailingComma;
                        }
                        if (commaPos >= keyStart && commaPos < valueEnd)
                        {
                            throw new FormatException("Comma selected inside a JSON value at index " + commaPos);
                        }
                        s.HasMatch = true;
                        s.KeyStart = keyStart;
                        s.ValueEnd = valueEnd;
                        s.CommaPos = commaPos;
                    }
                }
                if (atEnd)
                {
                    if (IsAt(s, '}'))
                    {
                        s.Index++;
                        return;
                    }
                    throw new FormatException("Unterminated object at index " + s.Index);
                }
                if (trailingComma < 0)
                {
                    throw new FormatException("Expected a comma at index " + s.Index);
                }
                pendingComma = trailingComma;
            }
        }

        private static JsoncEditResult RemoveFirst(string text, JsoncRule[] rules)
        {
            State s = new State();
            s.Text = text;
            s.Length = text.Length;
            s.Index = 0;
            s.Rules = rules;
            s.HasMatch = false;
            s.CommaPos = -1;
            try
            {
                SkipTrivia(s);
                if (s.Index >= s.Length)
                {
                    return new JsoncEditResult { Ok = true, Changed = false, Text = text, Error = null };
                }
                List<string> root = new List<string>();
                ReadValue(s, root, 0);
                SkipTrivia(s);
                if (s.Index < s.Length)
                {
                    throw new FormatException("Trailing content at index " + s.Index);
                }
            }
            catch (Exception ex)
            {
                return new JsoncEditResult { Ok = false, Changed = false, Text = text, Error = ex.Message };
            }
            if (!s.HasMatch)
            {
                return new JsoncEditResult { Ok = true, Changed = false, Text = text, Error = null };
            }
            if (s.ValueEnd < s.KeyStart)
            {
                return new JsoncEditResult { Ok = false, Changed = false, Text = text, Error = "JSON removal range is invalid." };
            }
            int firstStart = s.KeyStart;
            int firstLen = s.ValueEnd - s.KeyStart;
            int secondStart = -1;
            int secondLen = 0;
            if (s.CommaPos >= 0)
            {
                if (s.CommaPos < firstStart)
                {
                    secondStart = firstStart;
                    secondLen = firstLen;
                    firstStart = s.CommaPos;
                    firstLen = 1;
                }
                else
                {
                    secondStart = s.CommaPos;
                    secondLen = 1;
                }
            }
            if (firstStart < 0 || firstStart + firstLen > text.Length || (secondStart >= 0 && secondStart + secondLen > text.Length))
            {
                return new JsoncEditResult { Ok = false, Changed = false, Text = text, Error = "JSON removal range is outside the file." };
            }
            StringBuilder sb = new StringBuilder(text.Length - firstLen - secondLen);
            int cursor = 0;
            if (firstStart > cursor)
            {
                sb.Append(text, cursor, firstStart - cursor);
            }
            cursor = firstStart + firstLen;
            if (secondStart >= 0)
            {
                if (secondStart > cursor)
                {
                    sb.Append(text, cursor, secondStart - cursor);
                }
                if (secondStart + secondLen > cursor)
                {
                    cursor = secondStart + secondLen;
                }
            }
            if (cursor < text.Length)
            {
                sb.Append(text, cursor, text.Length - cursor);
            }
            return new JsoncEditResult { Ok = true, Changed = true, Text = sb.ToString(), Error = null };
        }

        public static JsoncEditResult RemoveProperties(string text, JsoncRule[] rules)
        {
            string current = text;
            bool changed = false;
            for (int guard = 0; guard < 10000; guard++)
            {
                JsoncEditResult step = RemoveFirst(current, rules);
                if (!step.Ok)
                {
                    return new JsoncEditResult { Ok = false, Changed = false, Text = text, Error = step.Error };
                }
                if (!step.Changed)
                {
                    return new JsoncEditResult { Ok = true, Changed = changed, Text = current, Error = null };
                }
                if (string.Equals(step.Text, current, StringComparison.Ordinal))
                {
                    return new JsoncEditResult { Ok = false, Changed = false, Text = text, Error = "JSON edit made no progress." };
                }
                current = step.Text;
                changed = true;
            }
            return new JsoncEditResult { Ok = false, Changed = false, Text = text, Error = "Too many JSON properties to remove." };
        }
    }
}
'@
    try {
        Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
        return ($null -ne ('ResetWindowPositions.JsoncEditor' -as [type]))
    }
    catch {
        return $false
    }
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
    if (Initialize-JsoncEditorType) {
        $typedRules = New-Object 'ResetWindowPositions.JsoncRule[]' $normalized.Count
        for ($index = 0; $index -lt $normalized.Count; $index++) {
            $ruleObj = New-Object ResetWindowPositions.JsoncRule
            $ruleObj.Name = [string]$normalized[$index].Name
            $ruleObj.ParentPath = $normalized[$index].ParentPath.ToArray()
            $typedRules[$index] = $ruleObj
        }
        $nativeResult = [ResetWindowPositions.JsoncEditor]::RemoveProperties($Text, $typedRules)
        return [pscustomobject]@{
            Ok      = [bool]$nativeResult.Ok
            Changed = [bool]$nativeResult.Changed
            Text    = [string]$nativeResult.Text
            Error   = $nativeResult.Error
        }
    }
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
        if ($step.Text -ceq $current) {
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
    $parentDir = Split-Path -Parent $FilePath
    $leafName = Split-Path -Leaf $FilePath
    if ([string]::IsNullOrEmpty($parentDir)) {
        [System.IO.File]::WriteAllText($FilePath, $Content, $utf8NoBom)
        return
    }
    $tempPath = Join-Path $parentDir ('.' + $leafName + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($tempPath, $Content, $utf8NoBom)
        if (Test-Path -LiteralPath $FilePath) {
            [System.IO.File]::Replace($tempPath, $FilePath, [NullString]::Value, $true)
        }
        else {
            Move-Item -LiteralPath $tempPath -Destination $FilePath -Force -ErrorAction Stop
        }
    }
    finally {
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
    }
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

function Resolve-System32Executable {
    param([Parameter(Mandatory = $true)][string]$FileName)
    if (-not [string]::IsNullOrEmpty([string]$env:SystemRoot)) {
        if ([Environment]::Is64BitOperatingSystem -and (-not [Environment]::Is64BitProcess)) {
            $sysnative = Join-Path (Join-Path $env:SystemRoot 'Sysnative') $FileName
            if (Test-Path -LiteralPath $sysnative) {
                return $sysnative
            }
        }
        $system32 = Join-Path (Join-Path $env:SystemRoot 'System32') $FileName
        if (Test-Path -LiteralPath $system32) {
            return $system32
        }
    }
    return $FileName
}

function Resolve-WindowsExecutable {
    param([Parameter(Mandatory = $true)][string]$FileName)
    if (-not [string]::IsNullOrEmpty([string]$env:SystemRoot)) {
        $candidate = Join-Path $env:SystemRoot $FileName
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }
    return $FileName
}

function Get-BackupRootDirectory {
    $baseRoot = $PSScriptRoot
    if ([string]::IsNullOrEmpty([string]$baseRoot)) {
        $baseRoot = (Get-Location).Path
    }
    return (Join-Path $baseRoot 'backups')
}

function Invoke-RegCommand {
    <#
        Each argument is a separate process argument. The runtime quotes arguments that
        contain spaces, so registry paths and hive files are not concatenated by hand.
        The exit code is saved immediately after the native call, before any pipeline.
        Windows PowerShell 5.1 can lose $LASTEXITCODE after piping a native command.
    #>
    param([Parameter(Mandatory = $true)][string[]]$Arguments)
    $exe = Resolve-System32Executable -FileName 'reg.exe'
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $exe @Arguments 2>&1
        $exitCode = $LASTEXITCODE
        if ($null -eq $exitCode) {
            $exitCode = -1
        }
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($item in @($output)) {
            if ($null -ne $item) {
                [void]$lines.Add($item.ToString())
            }
        }
        return [pscustomobject]@{
            ExitCode = [int]$exitCode
            Output   = ($lines.ToArray() -join "`n")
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
    if ($PsPath -match '^(?:Microsoft\.PowerShell\.Core\\)?Registry::(.+)$') {
        return [string]$Matches[1]
    }
    return $PsPath
}

function New-TimestampedBackupDirectory {
    param([Parameter(Mandatory = $true)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) {
        New-Item -ItemType Directory -Path $Root -Force -ErrorAction Stop | Out-Null
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dir = Join-Path $Root $stamp
    $suffix = 0
    while (Test-Path -LiteralPath $dir) {
        $suffix = $suffix + 1
        $dir = Join-Path $Root ('{0}-{1:d2}' -f $stamp, $suffix)
    }
    New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
    return $dir
}

function Export-RegistryKeyBackups {
    param(
        [string[]]$Keys,
        [Parameter(Mandatory = $true)][string]$BackupDirectory
    )
    if (-not (Test-Path -LiteralPath $BackupDirectory)) {
        New-Item -ItemType Directory -Path $BackupDirectory -Force -ErrorAction Stop | Out-Null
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

function Open-WinlogonKeyForWrite {
    $hive = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine,
        [Microsoft.Win32.RegistryView]::Registry64)
    try {
        $key = $hive.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon', $true)
        if ($null -eq $key) {
            $hive.Close()
            throw 'Winlogon key was not found or is not writable.'
        }
        return [pscustomobject]@{ Hive = $hive; Key = $key }
    }
    catch {
        $hive.Close()
        throw
    }
}

function Close-WinlogonKey {
    param($Handle)
    if ($null -eq $Handle) {
        return
    }
    if ($null -ne $Handle.Key) {
        $Handle.Key.Close()
    }
    if ($null -ne $Handle.Hive) {
        $Handle.Hive.Close()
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
    $handle = $null
    try {
        $handle = Open-WinlogonKeyForWrite
        $base = $handle.Key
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
        Close-WinlogonKey -Handle $handle
    }
    return [pscustomobject]$result
}

function Resume-ExplorerAutoRestart {
    param($State)
    $handle = $null
    try {
        $handle = Open-WinlogonKeyForWrite
        $base = $handle.Key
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
        Close-WinlogonKey -Handle $handle
    }
}

function Get-SessionProcesses {
    param([Parameter(Mandatory = $true)][string]$Name)
    $sessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    return @(Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ -and $_.SessionId -eq $sessionId })
}

function Test-ProcessRunning {
    param([Parameter(Mandatory = $true)][string]$Name)
    return ((Get-SessionProcesses -Name $Name).Count -gt 0)
}

function Stop-ExplorerUntilGone {
    param([int]$MaxAttempts = 10)
    $taskkillExe = Resolve-System32Executable -FileName 'taskkill.exe'
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $procs = @(Get-SessionProcesses -Name 'explorer')
        if ($procs.Count -eq 0) {
            Start-Sleep -Milliseconds 400
            if (-not (Test-ProcessRunning -Name 'explorer')) {
                return $true
            }
            $procs = @(Get-SessionProcesses -Name 'explorer')
        }
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            foreach ($proc in $procs) {
                & $taskkillExe /F /PID $proc.Id 2>$null | Out-Null
            }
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
    $explorerExe = Resolve-WindowsExecutable -FileName 'explorer.exe'
    try {
        Start-Process -FilePath $explorerExe -ErrorAction Stop | Out-Null
        return [pscustomobject]@{ Started = $true; AlreadyRunning = $false; Error = $null }
    }
    catch {
        return [pscustomobject]@{ Started = $false; AlreadyRunning = $false; Error = $_.Exception.Message }
    }
}

function Stop-ImageNames {
    param(
        [string[]]$Names,
        [int]$MaxPasses = 3
    )
    $taskkillExe = Resolve-System32Executable -FileName 'taskkill.exe'
    $sessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    $normalizedNames = New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Names)) {
        if ([string]::IsNullOrEmpty([string]$name)) {
            continue
        }
        $procName = ([string]$name) -replace '\.exe$', ''
        if (-not ($normalizedNames -contains $procName)) {
            [void]$normalizedNames.Add($procName)
        }
    }
    for ($pass = 1; $pass -le $MaxPasses; $pass++) {
        $targets = New-Object System.Collections.Generic.List[object]
        foreach ($procName in $normalizedNames) {
            foreach ($proc in @(Get-SessionProcesses -Name $procName)) {
                [void]$targets.Add([pscustomobject]@{ Id = [int]$proc.Id; Name = $procName })
            }
        }
        if ($targets.Count -eq 0) {
            break
        }
        foreach ($target in $targets) {
            Stop-Process -Id $target.Id -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 150
        foreach ($target in $targets) {
            $alive = Get-Process -Id $target.Id -ErrorAction SilentlyContinue
            if ($null -ne $alive -and $alive.SessionId -eq $sessionId -and $alive.ProcessName -ieq $target.Name) {
                $previous = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                try {
                    & $taskkillExe /F /PID $target.Id 2>$null | Out-Null
                }
                catch {
                }
                finally {
                    $ErrorActionPreference = $previous
                }
            }
        }
        Start-Sleep -Milliseconds 200
    }
    $still = New-Object System.Collections.Generic.List[string]
    foreach ($procName in $normalizedNames) {
        if (Test-ProcessRunning -Name $procName) {
            [void]$still.Add($procName)
        }
    }
    return @($still.ToArray())
}

function Clear-ExplorerWindowRegistry {
    param([Parameter(Mandatory = $true)][string]$BackupDirectory)
    $exportKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Streams',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StreamMRU',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\WindowPosition',
        'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU',
        'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags',
        'HKCU:\Software\Microsoft\Windows\Shell\BagMRU',
        'HKCU:\Software\Microsoft\Windows\Shell\Bags'
    )
    $deleteSubKeys = @(
        'Software\Microsoft\Windows\CurrentVersion\Explorer\Streams',
        'Software\Microsoft\Windows\CurrentVersion\Explorer\StreamMRU',
        'Software\Microsoft\Windows\CurrentVersion\Explorer\WindowPosition',
        'Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU',
        'Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags',
        'Software\Microsoft\Windows\Shell\BagMRU',
        'Software\Microsoft\Windows\Shell\Bags'
    )
    $propertyEdits = @(
        @{ SubKey = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Names = @('TaskbarRestoredPlacement', 'WindowPlacement', 'FolderViewOptions') }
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
    $cuHive = $null
    try {
        $cuHive = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
            [Microsoft.Win32.RegistryHive]::CurrentUser,
            [Microsoft.Win32.RegistryView]::Registry64)
        foreach ($edit in $propertyEdits) {
            $targetKey = $null
            try {
                $targetKey = $cuHive.OpenSubKey($edit.SubKey, $true)
                if ($null -eq $targetKey) {
                    continue
                }
                $existing = @($targetKey.GetValueNames())
                foreach ($propName in @($edit.Names)) {
                    $has = $false
                    foreach ($existingName in $existing) {
                        if ($existingName -ieq $propName) {
                            $has = $true
                            break
                        }
                    }
                    if ($has) {
                        $targetKey.DeleteValue($propName, $false)
                        $removedProperties = $removedProperties + 1
                    }
                }
            }
            catch {
                [void]$errors.Add(('HKCU\' + $edit.SubKey) + ': ' + $_.Exception.Message)
            }
            finally {
                if ($null -ne $targetKey) {
                    $targetKey.Close()
                }
            }
        }
        foreach ($subKey in $deleteSubKeys) {
            $probe = $null
            try {
                $probe = $cuHive.OpenSubKey($subKey, $false)
                if ($null -eq $probe) {
                    continue
                }
                $probe.Close()
                $probe = $null
                $cuHive.DeleteSubKeyTree($subKey, $false)
                $deletedKeys = $deletedKeys + 1
            }
            catch {
                [void]$errors.Add(('HKCU\' + $subKey) + ': ' + $_.Exception.Message)
            }
            finally {
                if ($null -ne $probe) {
                    $probe.Close()
                }
            }
        }
    }
    catch {
        [void]$errors.Add('HKCU: ' + $_.Exception.Message)
    }
    finally {
        if ($null -ne $cuHive) {
            $cuHive.Close()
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
    $parentSubKeys = @(
        'SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration',
        'SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Connectivity',
        'SYSTEM\CurrentControlSet\Control\GraphicsDrivers\ScaleFactors'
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
    $lmHive = $null
    try {
        $lmHive = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
            [Microsoft.Win32.RegistryHive]::LocalMachine,
            [Microsoft.Win32.RegistryView]::Registry64)
        foreach ($subKey in $parentSubKeys) {
            $readProbe = $null
            $parentKey = $null
            try {
                $readProbe = $lmHive.OpenSubKey($subKey, $false)
                if ($null -eq $readProbe) {
                    continue
                }
                $readProbe.Close()
                $readProbe = $null
                $parentKey = $lmHive.OpenSubKey($subKey, $true)
                if ($null -eq $parentKey) {
                    throw 'Key is not writable.'
                }
                $childNames = @($parentKey.GetSubKeyNames())
                foreach ($childName in $childNames) {
                    try {
                        $parentKey.DeleteSubKeyTree($childName, $false)
                        $deleted = $deleted + 1
                    }
                    catch {
                        [void]$errors.Add(('HKLM\' + $subKey + '\' + $childName) + ': ' + $_.Exception.Message)
                    }
                }
            }
            catch {
                [void]$errors.Add(('HKLM\' + $subKey) + ': ' + $_.Exception.Message)
            }
            finally {
                if ($null -ne $readProbe) {
                    $readProbe.Close()
                }
                if ($null -ne $parentKey) {
                    $parentKey.Close()
                }
            }
        }
    }
    catch {
        [void]$errors.Add('HKLM: ' + $_.Exception.Message)
    }
    finally {
        if ($null -ne $lmHive) {
            $lmHive.Close()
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
        if ([string]::IsNullOrEmpty($line)) {
            continue
        }
        if ($line -match '^(HKEY_USERS\\|HKU\\)') {
            $currentKey = $line
            if ($currentKey -ieq $rootUsers -or $currentKey -ieq $rootHku) {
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
        if ($line -match '^\s+(.+?)\s{2,}REG_[A-Za-z0-9_]+') {
            $valueName = ([string]$Matches[1]).Trim()
            if ($valueName -notlike 'iWindowPos*') {
                continue
            }
            $covered = $false
            foreach ($key in $keys) {
                if ($currentKey -ieq $key -or $currentKey.StartsWith($key + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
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

function Test-RegQueryContainsSubkey {
    param(
        [AllowEmptyString()][string]$QueryOutput,
        [Parameter(Mandatory = $true)][string]$HiveName,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )
    $rel = $RelativePath.Trim('\')
    $targetUsers = 'HKEY_USERS\' + $HiveName + '\' + $rel
    $targetHku = 'HKU\' + $HiveName + '\' + $rel
    foreach ($rawLine in ($QueryOutput -split "`n")) {
        $line = $rawLine.TrimEnd("`r")
        if ($line -ieq $targetUsers -or $line -ieq $targetHku) {
            return $true
        }
    }
    return $false
}

function Test-RegAccessUnavailable {
    param([AllowEmptyString()][string]$Text)
    return [bool]($Text -match '(?i)access is denied|拒绝访问|存取被拒|being used by another process|used by another process|sharing violation|另一个进程|正由另一|另一個程序')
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
        $inUse = (Test-FileInUse -Path $HiveFile) -or (Test-RegAccessUnavailable -Text ([string]$load.Output))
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
    $unavailable = $false
    if (-not $actionOk) {
        $unavailable = Test-RegAccessUnavailable -Text ([string]$actionError)
    }
    $inUseOnly = ([bool]$unavailable -and [bool]$outcome.Unloaded)
    return [pscustomobject]@{
        Loaded   = $true
        Cleaned  = $cleaned
        Unloaded = [bool]$outcome.Unloaded
        InUse    = $inUseOnly
        Failed   = (((-not $actionOk) -and (-not $unavailable)) -or (-not $outcome.Unloaded))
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
    }
    if ([string]::IsNullOrEmpty([string]$env:LocalAppData)) {
        return [pscustomobject]$summary
    }
    $root = Join-Path $env:LocalAppData 'Packages'
    if (-not (Test-Path -LiteralPath $root)) {
        return [pscustomobject]$summary
    }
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
                    $rootQuery = Invoke-RegCommand -Arguments @('query', ('HKU\' + $hiveName))
                    if ($rootQuery.ExitCode -ne 0) {
                        return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = [string]$rootQuery.Output }
                    }
                    if (-not (Test-RegQueryContainsSubkey -QueryOutput $rootQuery.Output -HiveName $hiveName -RelativePath 'LocalState')) {
                        return [pscustomobject]@{ Ok = $true; Cleaned = $false; Error = $null }
                    }
                    $localQuery = Invoke-RegCommand -Arguments @('query', ('HKU\' + $hiveName + '\LocalState'))
                    if ($localQuery.ExitCode -ne 0) {
                        return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = [string]$localQuery.Output }
                    }
                    if (-not (Test-RegQueryContainsSubkey -QueryOutput $localQuery.Output -HiveName $hiveName -RelativePath 'LocalState\ApplicationView')) {
                        return [pscustomobject]@{ Ok = $true; Cleaned = $false; Error = $null }
                    }
                    $key = 'HKU\' + $hiveName + '\LocalState\ApplicationView'
                    $del = Invoke-RegCommand -Arguments @('delete', $key, '/f')
                    if ($del.ExitCode -eq 0) {
                        return [pscustomobject]@{ Ok = $true; Cleaned = $true; Error = $null }
                    }
                    return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = [string]$del.Output }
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
            if ($hiveResult.Failed) {
                $anyFailed = $true
                $cleanErr = Format-SingleLineText -Text ([string]$hiveResult.Error)
                [void]$summary.FailureNotes.Add($file.Path + ': ' + $cleanErr)
            }
            elseif ($hiveResult.InUse) {
                $anyInUse = $true
                $cleanErr = Format-SingleLineText -Text ([string]$hiveResult.Error)
                if ([string]::IsNullOrEmpty($cleanErr)) {
                    [void]$summary.InUseNotes.Add($file.Path)
                }
                else {
                    [void]$summary.InUseNotes.Add($file.Path + ' (' + $cleanErr + ')')
                }
            }
        }
        if ($anyLoaded) { $summary.Loaded = $summary.Loaded + 1 }
        if ($anyCleaned) { $summary.Cleaned = $summary.Cleaned + 1 }
        if ($anyFailed) {
            $summary.Failed = $summary.Failed + 1
            $summary.Skipped = $summary.Skipped + 1
        }
        elseif ($anyInUse) {
            $summary.SkippedInUse = $summary.SkippedInUse + 1
            $summary.Skipped = $summary.Skipped + 1
        }
    }
    return [pscustomobject]$summary
}

function Clear-SessionViewCaches {
    $removed = 0
    $errors = New-Object System.Collections.Generic.List[string]
    $sessionRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\SessionInfo'
    if (Test-Path -LiteralPath $sessionRoot) {
        $sessions = @()
        try {
            $sessions = @(Get-ChildItem -LiteralPath $sessionRoot -ErrorAction Stop)
        }
        catch {
            [void]$errors.Add($sessionRoot + ': ' + $_.Exception.Message)
        }
        foreach ($session in $sessions) {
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
        $matchedKeys = @(Get-ChildItem -LiteralPath $sysRoot -Recurse -ErrorAction SilentlyContinue | Where-Object {
                $_.PSChildName -match '^(PersistedPickerData|PSR)$'
            } | Sort-Object { $_.PSPath.Length } -Descending)
        foreach ($matchedKey in $matchedKeys) {
            if (-not (Test-Path -LiteralPath $matchedKey.PSPath)) {
                continue
            }
            try {
                Remove-Item -LiteralPath $matchedKey.PSPath -Recurse -Force -ErrorAction Stop
                $removed = $removed + 1
            }
            catch {
                [void]$errors.Add($matchedKey.PSPath + ': ' + $_.Exception.Message)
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
    $dirs = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrEmpty([string]$env:LocalAppData)) {
        [void]$dirs.Add((Join-Path $env:LocalAppData 'Microsoft\Edge\User Data'))
        [void]$dirs.Add((Join-Path $env:LocalAppData 'Google\Chrome\User Data'))
        [void]$dirs.Add((Join-Path $env:LocalAppData 'BraveSoftware\Brave-Browser\User Data'))
        [void]$dirs.Add((Join-Path $env:LocalAppData 'Vivaldi\User Data'))
    }
    if (-not [string]::IsNullOrEmpty([string]$env:AppData)) {
        [void]$dirs.Add((Join-Path $env:AppData 'Opera Software\Opera Stable'))
        [void]$dirs.Add((Join-Path $env:AppData 'Opera Software\Opera GX Stable'))
    }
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
    if ([string]::IsNullOrEmpty([string]$env:AppData)) {
        return @()
    }
    $path = Join-Path $env:AppData 'Code\User\globalStorage\storage.json'
    $rules = @(
        @{ Name = 'windowsState'; ParentPath = @() }
    )
    return @(Edit-JsoncPropertiesFile -FilePath $path -Rules $rules)
}

function Test-IsReparseDirectory {
    param($DirectoryInfo)
    if ($null -eq $DirectoryInfo) {
        return $false
    }
    return (($DirectoryInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Find-ElectronWindowStateFilesUnderRoot {
    param(
        [Parameter(Mandatory = $true)][string]$RootPath,
        [Parameter(Mandatory = $true)][string[]]$TargetNames,
        [string[]]$ExcludeTopDirectories = @(),
        [int]$MaxDepth = 3
    )
    $found = New-Object System.Collections.Generic.List[object]
    $queue = New-Object System.Collections.Generic.Queue[object]
    $rootInfo = $null
    try {
        $rootInfo = New-Object System.IO.DirectoryInfo $RootPath
        if (-not $rootInfo.Exists) {
            return @()
        }
    }
    catch {
        return @()
    }
    $queue.Enqueue([pscustomobject]@{ Dir = $rootInfo; Depth = 0 })
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        $dirInfo = $current.Dir
        $depth = [int]$current.Depth
        $files = @()
        try {
            $files = @($dirInfo.GetFiles())
        }
        catch {
            $files = @()
        }
        foreach ($fileInfo in $files) {
            if ($TargetNames -contains $fileInfo.Name) {
                [void]$found.Add($fileInfo)
            }
        }
        if ($depth -ge $MaxDepth) {
            continue
        }
        $subDirs = @()
        try {
            $subDirs = @($dirInfo.GetDirectories())
        }
        catch {
            $subDirs = @()
        }
        foreach ($subDir in $subDirs) {
            if (Test-IsReparseDirectory -DirectoryInfo $subDir) {
                continue
            }
            if ($depth -eq 0 -and ($ExcludeTopDirectories -contains $subDir.Name)) {
                continue
            }
            $queue.Enqueue([pscustomobject]@{ Dir = $subDir; Depth = ($depth + 1) })
        }
    }
    return @($found.ToArray())
}

function Clear-ElectronWindowStateFiles {
    $names = @('window-state.json', 'bounds-info.json', 'window-state-main.json', '.window-state.json')
    $deleted = New-Object System.Collections.Generic.List[string]
    $failures = New-Object System.Collections.Generic.List[object]
    $roots = @(
        @{ Path = [string]$env:AppData; Exclude = @() },
        @{ Path = [string]$env:LocalAppData; Exclude = @('Temp', 'Packages') }
    )
    foreach ($entry in $roots) {
        $root = [string]$entry.Path
        if ([string]::IsNullOrEmpty($root) -or -not (Test-Path -LiteralPath $root)) {
            continue
        }
        $files = @(Find-ElectronWindowStateFilesUnderRoot -RootPath $root -TargetNames $names -ExcludeTopDirectories $entry.Exclude -MaxDepth 3)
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
    if ([string]::IsNullOrEmpty([string]$env:AppData)) {
        return [pscustomobject]@{ Status = 'Missing'; Error = $null }
    }
    $path = Join-Path $env:AppData 'qBittorrent\qBittorrent.ini'
    if (-not (Test-Path -LiteralPath $path)) {
        return [pscustomobject]@{ Status = 'Missing'; Error = $null }
    }
    try {
        $lines = @([System.IO.File]::ReadAllLines($path, [System.Text.Encoding]::UTF8))
        $filtered = @($lines | Where-Object { $_ -notmatch '^\s*(?![;#\[])[^=\r\n]*Geometry=' })
        if ($filtered.Count -eq $lines.Count) {
            return [pscustomobject]@{ Status = 'Unchanged'; Error = $null }
        }
        $content = if ($filtered.Count -eq 0) { '' } else { ($filtered -join "`r`n") + "`r`n" }
        Save-Utf8NoBomWithBackup -FilePath $path -Content $content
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
    $stillRunning = @(Stop-ImageNames -Names $processNames.ToArray())
    if ($stillRunning.Count -gt 0) {
        Add-WorkItem -List $work -Status 'Failed' -Code 'ProcessesStillRunning' -Subject ($stillRunning -join ', ')
    }
    else {
        Add-WorkItem -List $work -Status 'Succeeded' -Code 'ProcessesStopRequested' -Subject (($processNames.ToArray()) -join ', ')
    }
    if ($processNames.Count -gt 0) {
        Start-Sleep -Seconds 1
    }

    $explorerGone = $false
    if ($manageExplorer) {
        $autoRestart = Suspend-ExplorerAutoRestart
        if ($autoRestart.Changed) {
            Add-WorkItem -List $work -Status 'Succeeded' -Code 'AutoRestartDisabled' -Subject ''
        }
        if (-not $autoRestart.Ok) {
            Add-WorkItem -List $work -Status 'Failed' -Code 'AutoRestartDisableFailed' -Subject ([string]$autoRestart.Error)
            $explorerGone = [bool](Stop-ExplorerUntilGone -MaxAttempts 1)
        }
        else {
            $explorerGone = [bool](Stop-ExplorerUntilGone)
        }
    }

    if (-not $manageExplorer) {
        Write-Host $Ui.StepShellSkip -ForegroundColor DarkGray
        Add-WorkItem -List $work -Status 'Skipped' -Code 'ShellSkippedOnlyUwp' -Subject ''
    }
    else {
        Write-Host $Ui.StepShell -ForegroundColor Yellow
        if ($explorerGone -and (Test-ProcessRunning -Name 'explorer')) {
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
                    $backupDir = New-TimestampedBackupDirectory -Root (Get-BackupRootDirectory)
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
    }
    catch {
        Add-WorkItem -List $work -Status 'Failed' -Code 'UwpDetail' -Subject $_.Exception.Message
    }
    try {
        $wtResults = @(Clear-WindowsTerminalWindowState)
        Add-FileEditResults -List $work -SummaryCode 'WtSummary' -NoneCode 'WtNone' -UnsafeCode 'WtUnsafe' -FailedCode 'WtFailed' -Results $wtResults
    }
    catch {
        Add-WorkItem -List $work -Status 'Failed' -Code 'WtFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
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
                $backupDir = New-TimestampedBackupDirectory -Root (Get-BackupRootDirectory)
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
        try {
            $browserResults = @(Clear-ChromiumWindowPlacement)
            Add-FileEditResults -List $work -SummaryCode 'ChromiumSummary' -NoneCode 'ChromiumNone' -UnsafeCode 'ChromiumUnsafe' -FailedCode 'ChromiumFailed' -Results $browserResults
        }
        catch {
            Add-WorkItem -List $work -Status 'Failed' -Code 'ChromiumFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
        }
        try {
            $vsResults = @(Clear-VsCodeWindowState)
            Add-FileEditResults -List $work -SummaryCode 'VsCodeSummary' -NoneCode 'VsCodeNone' -UnsafeCode 'VsCodeUnsafe' -FailedCode 'VsCodeFailed' -Results $vsResults
        }
        catch {
            Add-WorkItem -List $work -Status 'Failed' -Code 'VsCodeFailed' -Subject (New-Detail -Parts @('', $_.Exception.Message))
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
