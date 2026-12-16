# Runs without Pester. From the repo root:
#   pwsh -NoProfile -File tests/Remove-JsoncProperties.Tests.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$enPath = Join-Path $root 'Reset-WindowPositions.ps1'
$zhPath = Join-Path $root 'Reset-WindowPositions_zh-CN.ps1'
$failed = 0
$passed = 0

function Write-Failure {
    param([string]$Name, [string]$Detail)
    $script:failed = $script:failed + 1
    Write-Host "FAIL $Name" -ForegroundColor Red
    if (-not [string]::IsNullOrEmpty($Detail)) {
        Write-Host $Detail
    }
}

function Write-Pass {
    param([string]$Name)
    $script:passed = $script:passed + 1
    Write-Host "PASS $Name"
}

function Get-ScriptAst {
    param([string]$Path)
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    return [pscustomobject]@{ Ast = $ast; Errors = @($errors) }
}

function Get-Region {
    param([string]$Text, [string]$Begin, [string]$End)
    $start = $Text.IndexOf($Begin)
    $stop = $Text.IndexOf($End)
    if ($start -lt 0 -or $stop -le $start) {
        throw "Markers $Begin / $End were not found."
    }
    return $Text.Substring($start, ($stop + $End.Length) - $start)
}

function Import-ScriptFunctions {
    param([string]$Path)
    $parsed = Get-ScriptAst -Path $Path
    if ($parsed.Errors.Count -gt 0) {
        throw ("Parse errors in {0}: {1}" -f $Path, (($parsed.Errors | ForEach-Object { $_.ToString() }) -join ' | '))
    }
    $functions = $parsed.Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
        }, $true)
    foreach ($fn in $functions) {
        Set-Item -Path ('Function:global:' + $fn.Name) -Value $fn.Body.GetScriptBlock()
    }
}

function Assert-Equal {
    param([string]$Name, $Actual, $Expected)
    if ([string]$Actual -ne [string]$Expected) {
        Write-Failure $Name ("EXPECTED:`n$Expected`nACTUAL:`n$Actual")
    }
    else {
        Write-Pass $Name
    }
}

function Assert-True {
    param([string]$Name, [bool]$Condition, [string]$Detail)
    if ($Condition) {
        Write-Pass $Name
    }
    else {
        Write-Failure $Name $Detail
    }
}

$enText = [System.IO.File]::ReadAllText($enPath)
$zhText = [System.IO.File]::ReadAllText($zhPath)
$enParsed = Get-ScriptAst -Path $enPath
$zhParsed = Get-ScriptAst -Path $zhPath
Assert-True 'english script parses' ($enParsed.Errors.Count -eq 0) (($enParsed.Errors | ForEach-Object { $_.ToString() }) -join "`n")
Assert-True 'chinese script parses' ($zhParsed.Errors.Count -eq 0) (($zhParsed.Errors | ForEach-Object { $_.ToString() }) -join "`n")

$enShared = Get-Region -Text $enText -Begin '# SHARED-REGION-BEGIN' -End '# SHARED-REGION-END'
$zhShared = Get-Region -Text $zhText -Begin '# SHARED-REGION-BEGIN' -End '# SHARED-REGION-END'
Assert-Equal 'shared region is identical' $zhShared $enShared

$enParams = $enParsed.Ast.ParamBlock.Extent.Text
$zhParams = $zhParsed.Ast.ParamBlock.Extent.Text
Assert-Equal 'param blocks match' $zhParams $enParams
Assert-True 'ResetDisplayTopology is a parameter' ($enParams -match 'ResetDisplayTopology') $enParams

function Get-UiHashtable {
    param($Ast)
    $assign = $Ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$Ui'
        }, $true) | Select-Object -First 1
    $right = $assign.Right
    if ($right -is [System.Management.Automation.Language.CommandExpressionAst]) {
        $right = $right.Expression
    }
    return $right
}

function Get-UiKeys {
    param($Ast)
    $table = Get-UiHashtable -Ast $Ast
    $keys = New-Object System.Collections.Generic.List[string]
    foreach ($pair in $table.KeyValuePairs) {
        $raw = [string]$pair.Item1.Value
        if ([string]::IsNullOrEmpty($raw)) {
            $raw = $pair.Item1.Extent.Text.Trim().Trim("'").Trim('"')
        }
        [void]$keys.Add($raw)
    }
    return @($keys.ToArray())
}

$enKeys = @(Get-UiKeys -Ast $enParsed.Ast)
$zhKeys = @(Get-UiKeys -Ast $zhParsed.Ast)
$missingInZh = @($enKeys | Where-Object { $zhKeys -notcontains $_ })
$missingInEn = @($zhKeys | Where-Object { $enKeys -notcontains $_ })
Assert-True 'UI keys match' (($missingInZh.Count -eq 0) -and ($missingInEn.Count -eq 0)) ("missing in zh: $($missingInZh -join ', '); missing in en: $($missingInEn -join ', ')")

$enBanner = ''
$zhBanner = ''
foreach ($pair in (Get-UiHashtable -Ast $enParsed.Ast).KeyValuePairs) {
    if ([string]$pair.Item1.Value -eq 'BannerStart') { $enBanner = $pair.Item2.Extent.Text }
}
foreach ($pair in (Get-UiHashtable -Ast $zhParsed.Ast).KeyValuePairs) {
    if ([string]$pair.Item1.Value -eq 'BannerStart') { $zhBanner = $pair.Item2.Extent.Text }
}
Assert-True 'banner strings differ by language' ($enBanner -ne $zhBanner) $enBanner

$referenced = [regex]::Matches($enShared, '\$Ui\.([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$missingRefs = @($referenced | Where-Object { $enKeys -notcontains $_ })
Assert-True 'shared region UI references exist' ($missingRefs.Count -eq 0) ($missingRefs -join ', ')

foreach ($needle in @(
        'ConvertFrom-Json',
        'ConvertTo-Json',
        'AuxilliaryPins',
        'Stop-Process -Name explorer',
        '$blocked = $true',
        'UwpStopped'
    )) {
    Assert-True "scripts do not contain $needle" (($enText.IndexOf($needle) -lt 0) -and ($zhText.IndexOf($needle) -lt 0)) $needle
}

foreach ($needle in @(
        'AutoRestartShell',
        'persistedWindowLayouts',
        'window_placement_popup',
        'app_window_placement',
        'Opera Software\Opera GX Stable',
        'Microsoft.WindowsTerminal_8wekyb3d8bbwe',
        'Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe',
        'elevated-state.json',
        'iWindowPos',
        'WT_SESSION',
        'taskkill.exe',
        'ResetDisplayTopology',
        'RegistryView]::Registry64',
        'Open-WinlogonKeyForWrite'
    )) {
    Assert-True "both scripts contain $needle" (($enText.Contains($needle)) -and ($zhText.Contains($needle))) $needle
}

function Get-CodeLines {
    param([string]$Text)
    $lines = New-Object System.Collections.Generic.List[string]
    $inBlockComment = $false
    foreach ($raw in @($Text -split "`n")) {
        $line = $raw.TrimEnd("`r").Trim()
        if ($inBlockComment) {
            if ($line -eq '#>' -or $line.EndsWith('#>')) {
                $inBlockComment = $false
            }
            continue
        }
        if ($line.StartsWith('<#')) {
            if (-not $line.Contains('#>')) {
                $inBlockComment = $true
            }
            continue
        }
        if ($line.StartsWith('#') -or $line -eq '') {
            continue
        }
        [void]$lines.Add($line)
    }
    return $lines
}

$fnMatch = [regex]::Match($enShared, '(?ms)^function Invoke-RegCommand \{.*?^\}')
Assert-True 'Invoke-RegCommand is present in the shared region' $fnMatch.Success 'function Invoke-RegCommand was not found'
$regLines = @(Get-CodeLines -Text $fnMatch.Value)
$callIndex = -1
for ($i = 0; $i -lt $regLines.Count; $i++) {
    if ($regLines[$i].Contains('& $exe @Arguments')) {
        $callIndex = $i
        break
    }
}
Assert-True 'Invoke-RegCommand contains a native reg.exe call' ($callIndex -ge 0) 'missing & $exe @Arguments'
$callLine = [string]$regLines[$callIndex]
Assert-True 'Invoke-RegCommand does not pipe the native call' ($callLine -notmatch '\|') ('native reg.exe call is still piped: ' + $callLine)
$nextLine = ''
if (($callIndex + 1) -lt $regLines.Count) {
    $nextLine = [string]$regLines[$callIndex + 1]
}
Assert-True 'Invoke-RegCommand saves LASTEXITCODE on the next statement' ($nextLine -eq '$exitCode = $LASTEXITCODE') ('expected $exitCode = $LASTEXITCODE immediately after the native call, found: ' + $nextLine)

Import-ScriptFunctions -Path $enPath

function Invoke-Remove {
    param([string]$Text, [object[]]$Rules)
    return Remove-JsoncProperties -Text $Text -Rules $Rules
}

$browserRules = @(
    @{ Name = 'window_placement'; ParentPath = @('browser') },
    @{ Name = 'window_placement_popup'; ParentPath = @('browser') },
    @{ Name = 'app_window_placement'; ParentPath = @('browser') }
)

$nested = '{"browser":{"window_placement":{"x":1},"window_placement_popup":{"x":2},"app_window_placement":{"app":{"left":[1]}},"keep":true},"other":{"window_placement":[1]},"list":["solo"]}'
$nestedExpected = '{"browser":{"keep":true},"other":{"window_placement":[1]},"list":["solo"]}'
$nestedResult = Invoke-Remove -Text $nested -Rules $browserRules
Assert-True 'nested removal ok' $nestedResult.Ok $nestedResult.Error
Assert-Equal 'nested objects and single-element arrays' $nestedResult.Text $nestedExpected

$onlyPlacement = '{"browser":{"window_placement":[1],"window_placement_popup":[2]},"keep":[3]}'
$onlyPlacementResult = Invoke-Remove -Text $onlyPlacement -Rules @(@{ Name = 'window_placement'; ParentPath = @('browser') })
Assert-Equal 'prefix key does not remove window_placement_popup' $onlyPlacementResult.Text '{"browser":{"window_placement_popup":[2]},"keep":[3]}'

$commentFile = @"
{
  // keep this comment "window_placement": 1
  "browser": {
    /* "window_placement_popup": {"x": 1} */
    "window_placement": 1,
    "keep": [1] // tail
  },
  "list": ["solo"]
}
"@
$commentExpected = @"
{
  // keep this comment "window_placement": 1
  "browser": {
    /* "window_placement_popup": {"x": 1} */
    
    "keep": [1] // tail
  },
  "list": ["solo"]
}
"@
$commentResult = Invoke-Remove -Text $commentFile -Rules @(@{ Name = 'window_placement'; ParentPath = @('browser') })
Assert-True 'jsonc edit ok' $commentResult.Ok $commentResult.Error
Assert-Equal 'jsonc comments and single-element arrays preserved' $commentResult.Text $commentExpected

$commentOnly = @"
{
  // "windowsState": {"x": 1}
  /* "windowsState": [1] */
  "keep": [1]
}
"@
$commentOnlyResult = Invoke-Remove -Text $commentOnly -Rules @(@{ Name = 'windowsState'; ParentPath = @() })
Assert-True 'comment-only property is unchanged' ((-not $commentOnlyResult.Changed) -and ($commentOnlyResult.Text -eq $commentOnly)) $commentOnlyResult.Text

Assert-Equal 'remove first trailing-comma property' (Invoke-Remove -Text '{"drop":[2],"keep":[1]}' -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{"keep":[1]}'
Assert-Equal 'remove last strict property' (Invoke-Remove -Text '{"keep":[1],"drop":[2]}' -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{"keep":[1]}'
Assert-Equal 'remove middle strict property' (Invoke-Remove -Text '{"a":[1],"drop":[2],"b":[3]}' -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{"a":[1],"b":[3]}'
Assert-Equal 'remove only property' (Invoke-Remove -Text '{"drop":[1]}' -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{}'
Assert-Equal 'remove last jsonc property with trailing comma' (Invoke-Remove -Text '{"keep":[1],"drop":[2],}' -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{"keep":[1],}'
Assert-Equal 'remove only jsonc property with trailing comma' (Invoke-Remove -Text '{"drop":[1],}' -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{}'

$leading = @"
{
  "browser": {
    "stay": [1]
  , "window_placement": { "left": 2 }
  , "also": [3]
  }
}
"@
$leadingExpected = @"
{
  "browser": {
    "stay": [1]
  , 
   "also": [3]
  }
}
"@
Assert-Equal 'leading comma middle property' (Invoke-Remove -Text $leading -Rules @(@{ Name = 'window_placement'; ParentPath = @('browser') })).Text $leadingExpected

$leadingLast = @"
{
  "stay": [1]
, "drop": [2]
}
"@
$leadingLastExpected = @"
{
  "stay": [1]
 
}
"@
Assert-Equal 'leading comma last property' (Invoke-Remove -Text $leadingLast -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text $leadingLastExpected

$leadingFirst = @"
{
  "drop": [2]
, "stay": [1]
}
"@
$leadingFirstExpected = @"
{
  
 "stay": [1]
}
"@
Assert-Equal 'leading comma first property' (Invoke-Remove -Text $leadingFirst -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text $leadingFirstExpected

$stringCase = '{"note":"a,b // { \"window_placement\": 1 }","browser":{"window_placement":1,"keep":"c,d"}}'
Assert-Equal 'strings and nested commas stay intact' (Invoke-Remove -Text $stringCase -Rules $browserRules).Text '{"note":"a,b // { \"window_placement\": 1 }","browser":{"keep":"c,d"}}'

$commentBetween = '{ "drop": 1, /* c */ "keep": [1] }'
Assert-Equal 'comment between properties is preserved' (Invoke-Remove -Text $commentBetween -Rules @(@{ Name = 'drop'; ParentPath = @() })).Text '{  /* c */ "keep": [1] }'

$state = '{"dismissedMessages":["setAsDefault"],"persistedWindowLayouts":[{"initialPosition":"1,2","initialSize":"3,4","tabLayout":[{"initialPosition":"9,9","profile":"p"}]}],"note":"initialPosition"}'
$stateRules = @(
    @{ Name = 'initialPosition'; ParentPath = @('persistedWindowLayouts') },
    @{ Name = 'initialSize'; ParentPath = @('persistedWindowLayouts') }
)
$stateExpected = '{"dismissedMessages":["setAsDefault"],"persistedWindowLayouts":[{"tabLayout":[{"initialPosition":"9,9","profile":"p"}]}],"note":"initialPosition"}'
Assert-Equal 'terminal state layout fields only' (Invoke-Remove -Text $state -Rules $stateRules).Text $stateExpected

$settings = @"
{
    // "initialPosition": "8,8",
    "initialPosition": "0,0",
    "profiles": { "list": [ { "name": "A" } ] }
}
"@
$settingsExpected = @"
{
    // "initialPosition": "8,8",
    
    "profiles": { "list": [ { "name": "A" } ] }
}
"@
Assert-Equal 'settings.jsonc root initialPosition' (Invoke-Remove -Text $settings -Rules @(@{ Name = 'initialPosition'; ParentPath = @() })).Text $settingsExpected

$crlf = "{`r`n  `"keep`": [1],`r`n  `"drop`": [2]`r`n}"
$crlfResult = Invoke-Remove -Text $crlf -Rules @(@{ Name = 'drop'; ParentPath = @() })
Assert-True 'CRLF edit ok' $crlfResult.Ok $crlfResult.Error
Assert-True 'CRLF untouched array and line endings stay' (($crlfResult.Text.Contains("`"keep`": [1]")) -and ($crlfResult.Text.Contains("`r`n")) -and ($crlfResult.Text -notmatch '"drop"')) $crlfResult.Text
Assert-True 'CRLF result has no doubled comma' ($crlfResult.Text -notmatch ',,') $crlfResult.Text

$unsafe = '{ "browser": { "window_placement": 1 '
$unsafeResult = Invoke-Remove -Text $unsafe -Rules $browserRules
Assert-True 'unsafe edit is rejected' ((-not $unsafeResult.Ok) -and ($unsafeResult.Text -eq $unsafe) -and (-not $unsafeResult.Changed)) $unsafeResult.Error

$escapedKey = '{"browser":{"\u0077indow_placement":{"left":1},"keep":[1]}}'
Assert-Equal 'unicode-escaped key is removed' (Invoke-Remove -Text $escapedKey -Rules @(@{ Name = 'window_placement'; ParentPath = @('browser') })).Text '{"browser":{"keep":[1]}}'

$adjacent = '{"browser":{"window_placement":1,"window_placement_popup":2,"app_window_placement":{"a":[1]},"keep":[9]}}'
Assert-Equal 'adjacent browser keys leave one separator' (Invoke-Remove -Text $adjacent -Rules $browserRules).Text '{"browser":{"keep":[9]}}'

$temp = Join-Path ([System.IO.Path]::GetTempPath()) ('rwp-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
try {
    $pref = Join-Path $temp 'Preferences'
    $originalPref = '{"browser":{"window_placement":{"left":1},"homepage":"https://example.test"},"extensions":{"settings":{"a":[1]}}}'
    [System.IO.File]::WriteAllText($pref, $originalPref)
    $first = Edit-JsoncPropertiesFile -FilePath $pref -Rules $browserRules
    Assert-Equal 'preferences file updated' $first.Status 'Updated'
    $bak = $pref + '.bak'
    Assert-Equal 'first backup is the original' ([System.IO.File]::ReadAllText($bak)) $originalPref
    $editedPref = [System.IO.File]::ReadAllText($pref)
    Assert-Equal 'preferences surgery keeps the single-element array' $editedPref '{"browser":{"homepage":"https://example.test"},"extensions":{"settings":{"a":[1]}}}'
    $bytes = [System.IO.File]::ReadAllBytes($pref)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Assert-True 'edited file has no UTF-8 BOM' (-not $hasBom) ([BitConverter]::ToString($bytes[0..2]))
    [System.IO.File]::WriteAllText($bak, 'stale-should-stay')
    $second = Edit-JsoncPropertiesFile -FilePath $pref -Rules $browserRules
    Assert-Equal 'second edit finds nothing' $second.Status 'Unchanged'
    Assert-Equal 'existing bak is not overwritten' ([System.IO.File]::ReadAllText($bak)) 'stale-should-stay'

    $stateFile = Join-Path $temp 'window-state.json'
    [System.IO.File]::WriteAllText($stateFile, '{"x":1}')
    Backup-FileOnce -FilePath $stateFile
    [System.IO.File]::WriteAllText($stateFile, '{"x":2}')
    Backup-FileOnce -FilePath $stateFile
    Assert-Equal 'electron-style second backup keeps the first copy' ([System.IO.File]::ReadAllText($stateFile + '.bak')) '{"x":1}'

    $previousAppData = $env:AppData
    $previousLocal = $env:LocalAppData
    $env:AppData = Join-Path $temp 'roaming'
    $env:LocalAppData = Join-Path $temp 'local'
    New-Item -ItemType Directory -Path (Join-Path $env:AppData 'Opera Software\Opera Stable') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:AppData 'Opera Software\Opera GX Stable') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:LocalAppData 'Google\Chrome\User Data\Default') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:AppData 'Code\User\globalStorage') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:LocalAppData 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:LocalAppData 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:AppData 'SomeApp') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $env:AppData 'qBittorrent') -Force | Out-Null

    $opera = Join-Path $env:AppData 'Opera Software\Opera Stable\Preferences'
    $operaGx = Join-Path $env:AppData 'Opera Software\Opera GX Stable\Preferences'
    $chrome = Join-Path $env:LocalAppData 'Google\Chrome\User Data\Default\Preferences'
    $operaText = '{"browser":{"window_placement":{"top":1},"window_placement_popup":{"top":2},"app_window_placement":{"app":{}},"keep":[1]}}'
    [System.IO.File]::WriteAllText($opera, $operaText)
    [System.IO.File]::WriteAllText($operaGx, $operaText)
    [System.IO.File]::WriteAllText($chrome, $operaText)
    $browserResults = @(Clear-ChromiumWindowPlacement)
    Assert-Equal 'three browser files updated' (@($browserResults | Where-Object { $_.Status -eq 'Updated' }).Count) 3
    Assert-Equal 'opera placement removed' ([System.IO.File]::ReadAllText($opera)) '{"browser":{"keep":[1]}}'
    Assert-Equal 'opera gx placement removed' ([System.IO.File]::ReadAllText($operaGx)) '{"browser":{"keep":[1]}}'
    Assert-True 'opera bak exists' (Test-Path -LiteralPath ($opera + '.bak')) $opera

    $storage = Join-Path $env:AppData 'Code\User\globalStorage\storage.json'
    [System.IO.File]::WriteAllText($storage, '{"windowsState":{"lastActiveWindow":1},"backupWorkspaces":{"folders":[{"path":"C:\\only"}]}}')
    $vs = Clear-VsCodeWindowState
    Assert-Equal 'vscode status' $vs.Status 'Updated'
    Assert-Equal 'vscode windowsState removed and single workspace kept' ([System.IO.File]::ReadAllText($storage)) '{"backupWorkspaces":{"folders":[{"path":"C:\\only"}]}}'

    $wtBase = Join-Path $env:LocalAppData 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
    $previewBase = Join-Path $env:LocalAppData 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState'
    $settingsPath = Join-Path $wtBase 'settings.json'
    $statePath = Join-Path $wtBase 'state.json'
    $elevatedPath = Join-Path $previewBase 'elevated-state.json'
    [System.IO.File]::WriteAllText($settingsPath, "{`n    // `"initialPosition`": `"8,8`",`n    `"initialPosition`": `"0,0`",`n    `"profiles`": { `"list`": [ { `"name`": `"A`" } ] }`n}`n")
    [System.IO.File]::WriteAllText($statePath, '{"dismissedMessages":["setAsDefault"],"persistedWindowLayouts":[{"initialPosition":"1,2","initialSize":"3,4","tabLayout":[{"profile":"{guid}"}]}]}')
    [System.IO.File]::WriteAllText($elevatedPath, '{"dismissedMessages":["setAsDefault"],"persistedWindowLayouts":[{"initialPosition":"5,6","initialSize":"7,8","tabLayout":[{"profile":"preview"}]}]}')
    $wt = @(Clear-WindowsTerminalWindowState)
    Assert-Equal 'three terminal files updated' (@($wt | Where-Object { $_.Status -eq 'Updated' }).Count) 3
    Assert-True 'terminal settings comment remains' ([System.IO.File]::ReadAllText($settingsPath).Contains('// "initialPosition"')) ([System.IO.File]::ReadAllText($settingsPath))
    Assert-True 'terminal settings real initialPosition is gone' (-not [System.IO.File]::ReadAllText($settingsPath).Contains('"initialPosition": "0,0"')) ([System.IO.File]::ReadAllText($settingsPath))
    Assert-True 'terminal settings single profile remains' ([System.IO.File]::ReadAllText($settingsPath).Contains('[ { "name": "A" } ]')) ([System.IO.File]::ReadAllText($settingsPath))
    Assert-Equal 'terminal state keeps dismissed messages and tabs' ([System.IO.File]::ReadAllText($statePath)) '{"dismissedMessages":["setAsDefault"],"persistedWindowLayouts":[{"tabLayout":[{"profile":"{guid}"}]}]}'
    Assert-True 'preview elevated state removed sizes' (-not ([System.IO.File]::ReadAllText($elevatedPath).Contains('"initialSize"'))) ([System.IO.File]::ReadAllText($elevatedPath))

    $electronPath = Join-Path $env:AppData 'SomeApp\window-state.json'
    $hiddenPath = Join-Path $env:AppData 'SomeApp\.window-state.json'
    [System.IO.File]::WriteAllText($electronPath, '{"width":1}')
    [System.IO.File]::WriteAllText($hiddenPath, '{"width":2}')
    $deepRoot = Join-Path $env:AppData 'a\b\c\d'
    New-Item -ItemType Directory -Path $deepRoot -Force | Out-Null
    $deepFile = Join-Path $deepRoot 'window-state.json'
    [System.IO.File]::WriteAllText($deepFile, '{"width":9}')
    $electron = Clear-ElectronWindowStateFiles
    Assert-True 'depth-3 electron file deleted' (-not (Test-Path -LiteralPath $electronPath)) $electronPath
    Assert-Equal 'electron bak created once' ([System.IO.File]::ReadAllText($electronPath + '.bak')) '{"width":1}'
    Assert-True 'hidden electron file deleted' (-not (Test-Path -LiteralPath $hiddenPath)) $hiddenPath
    Assert-True 'deeper than depth 3 is left alone' (Test-Path -LiteralPath $deepFile) $deepFile
    [System.IO.File]::WriteAllText($electronPath, '{"width":3}')
    Clear-ElectronWindowStateFiles | Out-Null
    Assert-Equal 'second electron delete does not replace bak' ([System.IO.File]::ReadAllText($electronPath + '.bak')) '{"width":1}'

    $ini = Join-Path $env:AppData 'qBittorrent\qBittorrent.ini'
    [System.IO.File]::WriteAllText($ini, "[General]`r`nGeometry=abc`r`nDownloads=1`r`n")
    $qb = Clear-QBittorrentGeometry
    Assert-Equal 'qbittorrent updated' $qb.Status 'Updated'
    $iniText = [System.IO.File]::ReadAllText($ini)
    Assert-True 'geometry line removed' ($iniText -notmatch 'Geometry=') $iniText
    Assert-True 'downloads line kept' ($iniText.Contains('Downloads=1')) $iniText
    Assert-True 'qbittorrent keeps trailing CRLF' ($iniText.EndsWith("`r`n")) $iniText
    Assert-True 'qb bak has geometry' ([System.IO.File]::ReadAllText($ini + '.bak').Contains('Geometry=abc')) ''

    $env:AppData = $previousAppData
    $env:LocalAppData = $previousLocal
}
finally {
    if (Test-Path -LiteralPath $temp) {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}

$locked = Join-Path ([System.IO.Path]::GetTempPath()) ('rwp-lock-' + [guid]::NewGuid().ToString('N'))
[System.IO.File]::WriteAllText($locked, 'x')
Assert-True 'unlocked file is not in use' (-not (Test-FileInUse -Path $locked)) $locked
$stream = [System.IO.File]::Open($locked, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
try {
    Assert-True 'locked file is in use' (Test-FileInUse -Path $locked) $locked
}
finally {
    $stream.Dispose()
    Remove-Item -LiteralPath $locked -Force
}

Assert-Equal 'HKCU path conversion' (ConvertTo-RegExePath -PsPath 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags') 'HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags'
Assert-Equal 'HKLM path conversion' (ConvertTo-RegExePath -PsPath 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration') 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration'
Assert-True 'access denied is unavailable' (Test-RegAccessUnavailable -Text ('ERROR: Access is denied.' + [char]10 + 'System.Management.Automation.RemoteException')) 'Access is denied'
Assert-True 'chinese access denied is unavailable' (Test-RegAccessUnavailable -Text ([string]([char]0x62D2) + [char]0x7EDD + [char]0x8BBF + [char]0x95EE + [char]0x3002)) 'denied-zh'
Assert-True 'sharing violation is unavailable' (Test-RegAccessUnavailable -Text 'The process cannot access the file because it is being used by another process.') 'sharing'
Assert-True 'unrelated reg error is available' (-not (Test-RegAccessUnavailable -Text 'ERROR: Invalid key name.')) 'Invalid key name'

$backupRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('rwp-bak-' + [guid]::NewGuid().ToString('N'))
try {
    $firstDir = New-TimestampedBackupDirectory -Root $backupRoot
    $secondDir = New-TimestampedBackupDirectory -Root $backupRoot
    Assert-True 'backup directories differ' ($firstDir -ne $secondDir) "$firstDir vs $secondDir"
    [System.IO.File]::WriteAllText((Join-Path $firstDir 'keep.txt'), 'keep')
    $thirdDir = New-TimestampedBackupDirectory -Root $backupRoot
    Assert-Equal 'earlier backup file was not overwritten' ([System.IO.File]::ReadAllText((Join-Path $firstDir 'keep.txt'))) 'keep'
    Assert-True 'third backup is another directory' (($thirdDir -ne $firstDir) -and ($thirdDir -ne $secondDir)) $thirdDir
}
finally {
    if (Test-Path -LiteralPath $backupRoot) {
        Remove-Item -LiteralPath $backupRoot -Recurse -Force
    }
}

$query = @"
HKEY_USERS\RWPabc

HKEY_USERS\RWPabc\LocalState\ApplicationView
    SomethingElse    REG_DWORD    0x1

HKEY_USERS\RWPabc\Windows
    iWindowPosX    REG_DWORD    0xa
    iWindowPosY    REG_DWORD    0xb
    Other    REG_SZ    keep

HKEY_USERS\RWPabc\iWindowPosCache
    foo    REG_DWORD    0x1

HKEY_USERS\RWPabc\NotWindow
    Theme    REG_SZ    dark
"@
$plan = Get-HeliumDeletionPlan -QueryOutput $query -HiveName 'RWPabc'
$keyTexts = @($plan.Keys | ForEach-Object { [string]$_ })
$valueTexts = @($plan.Values | ForEach-Object { $_.Key + '!' + $_.Name })
Assert-True 'ApplicationView key selected' ($keyTexts -contains 'HKEY_USERS\RWPabc\LocalState\ApplicationView') ($keyTexts -join ' | ')
Assert-True 'iWindowPos key selected' ($keyTexts -contains 'HKEY_USERS\RWPabc\iWindowPosCache') ($keyTexts -join ' | ')
Assert-True 'root hive is not selected' ($keyTexts -notcontains 'HKEY_USERS\RWPabc') ($keyTexts -join ' | ')
Assert-True 'unrelated key is not selected' ($keyTexts -notcontains 'HKEY_USERS\RWPabc\NotWindow') ($keyTexts -join ' | ')
Assert-True 'iWindowPos values selected' (($valueTexts -contains 'HKEY_USERS\RWPabc\Windows!iWindowPosX') -and ($valueTexts -contains 'HKEY_USERS\RWPabc\Windows!iWindowPosY')) ($valueTexts -join ' | ')
Assert-True 'unrelated value is not selected' ($valueTexts -notcontains 'HKEY_USERS\RWPabc\Windows!Other') ($valueTexts -join ' | ')
Assert-True 'value under a deleted key is not listed separately' (@($valueTexts | Where-Object { $_ -like '*ApplicationView*' }).Count -eq 0) ($valueTexts -join ' | ')
Assert-True 'deeper key is ordered first' ($keyTexts[0].Length -ge $keyTexts[1].Length) ($keyTexts -join ' | ')

$fixtureRoot = Join-Path $PSScriptRoot 'fixtures'
function Read-Fixture {
    param([string]$Name)
    return [System.IO.File]::ReadAllText((Join-Path $fixtureRoot $Name))
}
$fixtureCases = @(
    @{ Name = 'fixture nested objects and arrays'; Input = 'nested.json'; Expected = 'nested.expected.json'; Rules = $browserRules },
    @{ Name = 'fixture trailing comma'; Input = 'trailing-comma.json'; Expected = 'trailing-comma.expected.json'; Rules = @(@{ Name = 'drop'; ParentPath = @() }) },
    @{ Name = 'fixture jsonc comments'; Input = 'jsonc-comments.jsonc'; Expected = 'jsonc-comments.expected.jsonc'; Rules = @(@{ Name = 'window_placement'; ParentPath = @('browser') }) },
    @{ Name = 'fixture leading comma'; Input = 'leading-comma.jsonc'; Expected = 'leading-comma.expected.jsonc'; Rules = @(@{ Name = 'window_placement'; ParentPath = @('browser') }) },
    @{ Name = 'fixture terminal state'; Input = 'wt-state.json'; Expected = 'wt-state.expected.json'; Rules = $stateRules },
    @{ Name = 'fixture terminal settings'; Input = 'wt-settings.jsonc'; Expected = 'wt-settings.expected.jsonc'; Rules = @(@{ Name = 'initialPosition'; ParentPath = @() }) }
)
foreach ($case in $fixtureCases) {
    $fixtureResult = Invoke-Remove -Text (Read-Fixture $case.Input) -Rules $case.Rules
    Assert-True ($case.Name + ' ok') $fixtureResult.Ok $fixtureResult.Error
    Assert-Equal $case.Name $fixtureResult.Text (Read-Fixture $case.Expected)
}
$commentFixture = Read-Fixture 'comment-property.jsonc'
$commentFixtureResult = Invoke-Remove -Text $commentFixture -Rules @(@{ Name = 'windowsState'; ParentPath = @() })
Assert-True 'fixture property inside comments is not removed' ((-not $commentFixtureResult.Changed) -and ($commentFixtureResult.Text -eq $commentFixture)) $commentFixtureResult.Text
$unsafeFixture = Read-Fixture 'unsafe.json'
$unsafeFixtureResult = Invoke-Remove -Text $unsafeFixture -Rules $browserRules
Assert-True 'fixture unsafe file is rejected' ((-not $unsafeFixtureResult.Ok) -and ($unsafeFixtureResult.Text -eq $unsafeFixture)) $unsafeFixtureResult.Error

$Ui = @{ StatusSucceeded = 'succeeded'; Demo = 'updated {0} unchanged {1}' }
$line = Format-WorkLine -Item ([pscustomobject]@{ Status = 'Succeeded'; Code = 'Demo'; Subject = (New-Detail -Parts @('2', '3')) })
Assert-Equal 'work line formatting' $line 'succeeded: updated 2 unchanged 3'

# Regression tests for script fixes
$enBytes = [System.IO.File]::ReadAllBytes($enPath)
$zhBytes = [System.IO.File]::ReadAllBytes($zhPath)
Assert-True 'english script has UTF-8 BOM' ($enBytes.Length -ge 3 -and $enBytes[0] -eq 0xEF -and $enBytes[1] -eq 0xBB -and $enBytes[2] -eq 0xBF) 'missing BOM'
Assert-True 'chinese script has UTF-8 BOM' ($zhBytes.Length -ge 3 -and $zhBytes[0] -eq 0xEF -and $zhBytes[1] -eq 0xBB -and $zhBytes[2] -eq 0xBF) 'missing BOM'
Assert-True 'scripts do not assign to automatic $matches variable' (($enShared -notmatch '\$matches\s*=') -and ($zhShared -notmatch '\$matches\s*=')) 'found $matches assignment'
Assert-True 'settings.dat cleanup does not parse localized unable to find text' ($enShared.IndexOf('unable to find') -lt 0) 'found localized unable to find check'

foreach ($badJson in @(
        '{"x": TRUE, "drop": 1}',
        '{"x": False, "drop": 1}',
        '{"x": NULL, "drop": 1}',
        '{"x": "\N", "drop": 1}',
        '{"x": "\T", "drop": 1}',
        '{"x": "\U0041", "drop": 1}'
    )) {
    $badRes = Invoke-Remove -Text $badJson -Rules @(@{ Name = 'drop'; ParentPath = @() })
    Assert-True ("strict jsonc rejects invalid syntax: $badJson") ((-not $badRes.Ok) -and ($badRes.Text -eq $badJson)) ($badRes.Text)
    $fallbackRules = Get-JsoncRuleList -Rules @(@{ Name = 'drop'; ParentPath = @() })
    $fallbackRes = Remove-FirstJsoncProperty -Text $badJson -Rules $fallbackRules
    Assert-True ("powershell fallback rejects invalid syntax: $badJson") ((-not $fallbackRes.Ok) -and ($fallbackRes.Text -eq $badJson)) ($fallbackRes.Text)
}

$bigItems = (1..1500 | ForEach-Object { '"k' + $_ + '":{"a":12345,"b":"sample string","c":[1,2,3,true,false,null]}' }) -join ','
$bigJson = '{"browser":{"window_placement":{"left":1},"window_placement_popup":{"left":2},"app_window_placement":{"x":3},"keep":true},' + $bigItems + '}'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$bigRes = Invoke-Remove -Text $bigJson -Rules $browserRules
$sw.Stop()
Assert-True 'large json edit ok and changed' ($bigRes.Ok -and $bigRes.Changed) $bigRes.Error
Assert-True 'large json edit removes all browser placement keys' ((-not $bigRes.Text.Contains('window_placement')) -and ($bigRes.Text.Contains('"keep":true'))) ''
Assert-True 'large json edit completes quickly (<5s)' ($sw.ElapsedMilliseconds -lt 5000) ("elapsed ms: " + $sw.ElapsedMilliseconds)

$savedAppData = $env:AppData
$savedLocalAppData = $env:LocalAppData
try {
    $env:AppData = ''
    $env:LocalAppData = ''
    $uwpEmpty = Clear-UwpWindowHives
    Assert-Equal 'Clear-UwpWindowHives handles empty LocalAppData' $uwpEmpty.Attempted 0
    $chromEmpty = @(Clear-ChromiumWindowPlacement)
    Assert-Equal 'Clear-ChromiumWindowPlacement handles empty env vars' $chromEmpty.Count 0
    $vsEmpty = @(Clear-VsCodeWindowState)
    Assert-Equal 'Clear-VsCodeWindowState handles empty AppData' $vsEmpty.Count 0
    $qbEmpty = Clear-QBittorrentGeometry
    Assert-Equal 'Clear-QBittorrentGeometry handles empty AppData' $qbEmpty.Status 'Missing'
}
finally {
    $env:AppData = $savedAppData
    $env:LocalAppData = $savedLocalAppData
}

$lockTemp = Join-Path ([System.IO.Path]::GetTempPath()) ('rwp-qblock-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $lockTemp 'qBittorrent') -Force | Out-Null
$lockedIni = Join-Path $lockTemp 'qBittorrent\qBittorrent.ini'
[System.IO.File]::WriteAllText($lockedIni, "[General]`r`nGeometry=abc`r`n")
$savedAppData2 = $env:AppData
$lockStream = $null
try {
    $env:AppData = $lockTemp
    $lockStream = [System.IO.File]::Open($lockedIni, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $qbLocked = Clear-QBittorrentGeometry
    Assert-Equal 'locked qBittorrent.ini reports Failed instead of Unchanged' $qbLocked.Status 'Failed'
}
finally {
    if ($null -ne $lockStream) { $lockStream.Dispose() }
    $env:AppData = $savedAppData2
    if (Test-Path -LiteralPath $lockTemp) { Remove-Item -LiteralPath $lockTemp -Recurse -Force }
}

$spaceQuery = @"
HKEY_USERS\RWPabc\Windows
    iWindowPos 1920x1080    REG_DWORD    0x1
    Other Value    REG_SZ    keep

HKEY_USERS\RWPabc\LocalState\ApplicationView
HKEY_USERS\RWPabc\LocalState\applicationview\Sub
    iWindowPosSub    REG_DWORD    0x2
"@
$spacePlan = Get-HeliumDeletionPlan -QueryOutput $spaceQuery -HiveName 'RWPabc'
$spaceValues = @($spacePlan.Values | ForEach-Object { $_.Key + '!' + $_.Name })
Assert-True 'iWindowPos value with spaces is selected' ($spaceValues -contains 'HKEY_USERS\RWPabc\Windows!iWindowPos 1920x1080') ($spaceValues -join ' | ')
Assert-True 'value under differently-cased covered key is not listed separately' ($spaceValues -notcontains 'HKEY_USERS\RWPabc\LocalState\applicationview\Sub!iWindowPosSub') ($spaceValues -join ' | ')

$subkeyQuery = @"
HKEY_USERS\RWPabc\LocalState
HKEY_USERS\RWPabc\LocalStateOther
HKEY_USERS\RWPabc\LocalState\ApplicationView
"@
Assert-True 'subkey helper matches exact LocalState' (Test-RegQueryContainsSubkey -QueryOutput $subkeyQuery -HiveName 'RWPabc' -RelativePath 'LocalState') ''
Assert-True 'subkey helper matches case-insensitively' (Test-RegQueryContainsSubkey -QueryOutput $subkeyQuery -HiveName 'RWPabc' -RelativePath 'localstate\applicationview') ''
Assert-True 'subkey helper does not prefix-match' (-not (Test-RegQueryContainsSubkey -QueryOutput $subkeyQuery -HiveName 'RWPabc' -RelativePath 'Local')) ''
Assert-True 'subkey helper ignores indented lines' (-not (Test-RegQueryContainsSubkey -QueryOutput '    HKEY_USERS\RWPabc\LocalState' -HiveName 'RWPabc' -RelativePath 'LocalState')) ''

# Second-pass hardening regression tests
Assert-True 'scripts do not call bare Start-Process explorer.exe' (($enShared.IndexOf("Start-Process -FilePath 'explorer.exe'") -lt 0) -and ($zhShared.IndexOf("Start-Process -FilePath 'explorer.exe'") -lt 0)) 'bare explorer.exe found'
Assert-True 'scripts do not call bare & taskkill.exe' (($enShared.IndexOf('& taskkill.exe') -lt 0) -and ($zhShared.IndexOf('& taskkill.exe') -lt 0)) 'bare taskkill.exe found'
Assert-True 'scripts use RegistryKey DeleteSubKeyTree instead of RegistryProvider Remove-Item on ShellBags' ($enShared.Contains('DeleteSubKeyTree')) 'missing DeleteSubKeyTree'

$regResolved = Resolve-System32Executable -FileName 'reg.exe'
$taskkillResolved = Resolve-System32Executable -FileName 'taskkill.exe'
$explorerResolved = Resolve-WindowsExecutable -FileName 'explorer.exe'
Assert-True 'reg.exe resolves to a rooted path' ([System.IO.Path]::IsPathRooted($regResolved) -and (Test-Path -LiteralPath $regResolved)) $regResolved
Assert-True 'taskkill.exe resolves to a rooted path' ([System.IO.Path]::IsPathRooted($taskkillResolved) -and (Test-Path -LiteralPath $taskkillResolved)) $taskkillResolved
Assert-True 'explorer.exe resolves to a rooted path' ([System.IO.Path]::IsPathRooted($explorerResolved) -and (Test-Path -LiteralPath $explorerResolved)) $explorerResolved
Assert-True 'Get-BackupRootDirectory works when PSScriptRoot is empty' ((Get-BackupRootDirectory).EndsWith('\backups')) (Get-BackupRootDirectory)

Assert-True 'traditional chinese access denied is unavailable' (Test-RegAccessUnavailable -Text ([string]([char]0x5B58) + [char]0x53D6 + [char]0x88AB + [char]0x62D2)) 'denied-zh-tw'
Assert-Equal 'Registry:: provider path conversion' (ConvertTo-RegExePath -PsPath 'Microsoft.PowerShell.Core\Registry::HKEY_CURRENT_USER\Software\Test') 'HKEY_CURRENT_USER\Software\Test'

$strRuleSingle = Remove-JsoncProperties -Text '{"initialPosition":"0,0","keep":1}' -Rules 'initialPosition'
Assert-Equal 'string rule removes root property' $strRuleSingle.Text '{"keep":1}'
$strRuleArray = Remove-JsoncProperties -Text '{"a":1,"drop":2}' -Rules @('drop')
Assert-Equal 'string array rule removes root property' $strRuleArray.Text '{"a":1}'

$Ui = @{
    StatusSkipped = 'skipped'
    StatusFailed  = 'failed'
    TwoArgs       = 'file {0} err {1}'
    OneArg        = 'failed: {0}'
}
$braceCollision = Format-WorkLine -Item ([pscustomobject]@{
        Status  = 'Skipped'
        Code    = 'TwoArgs'
        Subject = (New-Detail -Parts @('C:\Users\{1}\settings.json', 'bad json'))
    })
Assert-Equal 'Format-WorkLine does not corrupt {1} inside first argument' $braceCollision 'skipped: file C:\Users\{1}\settings.json err bad json'
$emptySubjectLine = Format-WorkLine -Item ([pscustomobject]@{
        Status  = 'Failed'
        Code    = 'OneArg'
        Subject = ''
    })
Assert-Equal 'Format-WorkLine replaces placeholder on empty subject' $emptySubjectLine 'failed: failed: '
Assert-Equal 'Format-SingleLineText collapses multiline reg output' (Format-SingleLineText -Text "ERROR: Access is denied.`r`nMore detail`n") 'ERROR: Access is denied. More detail'

$origInvokeReg = (Get-Command -Name 'Invoke-RegCommand' -CommandType Function).ScriptBlock
try {
    Set-Item -Path 'Function:global:Invoke-RegCommand' -Value {
        param([string[]]$Arguments)
        if ($Arguments[0] -eq 'load') {
            return [pscustomobject]@{ ExitCode = 0; Output = '' }
        }
        if ($Arguments[0] -eq 'unload') {
            return [pscustomobject]@{ ExitCode = 1; Output = 'ERROR: Access is denied.' }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = '' }
    }
    $stuckHive = Invoke-LoadedHiveAction -HiveFile 'C:\dummy\settings.dat' -Action {
        param($h)
        return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = 'ERROR: Access is denied.' }
    }
    Assert-True 'unload failure is marked Failed and not swallowed as InUse' ($stuckHive.Failed -and (-not $stuckHive.InUse) -and (-not $stuckHive.Unloaded)) ("Failed=$($stuckHive.Failed) InUse=$($stuckHive.InUse)")

    Set-Item -Path 'Function:global:Invoke-RegCommand' -Value {
        param([string[]]$Arguments)
        return [pscustomobject]@{ ExitCode = 0; Output = '' }
    }
    $cleanUnloadUnavailable = Invoke-LoadedHiveAction -HiveFile 'C:\dummy\settings.dat' -Action {
        param($h)
        return [pscustomobject]@{ Ok = $false; Cleaned = $false; Error = 'ERROR: Access is denied.' }
    }
    Assert-True 'access denied with successful unload is marked InUse and not Failed' ($cleanUnloadUnavailable.InUse -and (-not $cleanUnloadUnavailable.Failed) -and $cleanUnloadUnavailable.Unloaded) ("Failed=$($cleanUnloadUnavailable.Failed) InUse=$($cleanUnloadUnavailable.InUse)")
}
finally {
    Set-Item -Path 'Function:global:Invoke-RegCommand' -Value $origInvokeReg
}

$p2Temp = Join-Path ([System.IO.Path]::GetTempPath()) ('rwp-p2-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $p2Temp -Force | Out-Null
$savedApp = $env:AppData
$savedLoc = $env:LocalAppData
try {
    $env:AppData = Join-Path $p2Temp 'roaming'
    $env:LocalAppData = Join-Path $p2Temp 'local'
    New-Item -ItemType Directory -Path (Join-Path $env:AppData 'qBittorrent') -Force | Out-Null
    $qbIni = Join-Path $env:AppData 'qBittorrent\qBittorrent.ini'
    $qbContent = @(
        '; MainWindow\Geometry=commented',
        '# Geometry=hash-comment',
        '[Application]',
        'Session\DefaultSavePath=D:\Courses\Geometry=101',
        'MainWindow\geometry=@ByteArray(123)',
        'Preferences\General\Geometry=@ByteArray(456)'
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($qbIni, $qbContent + "`r`n")
    $qbRes = Clear-QBittorrentGeometry
    Assert-Equal 'qbittorrent precision edit status' $qbRes.Status 'Updated'
    $qbAfter = [System.IO.File]::ReadAllText($qbIni)
    Assert-True 'qbittorrent keeps semicolon comment with Geometry=' ($qbAfter.Contains('; MainWindow\Geometry=commented')) $qbAfter
    Assert-True 'qbittorrent keeps hash comment with Geometry=' ($qbAfter.Contains('# Geometry=hash-comment')) $qbAfter
    Assert-True 'qbittorrent keeps value containing Geometry=' ($qbAfter.Contains('Session\DefaultSavePath=D:\Courses\Geometry=101')) $qbAfter
    Assert-True 'qbittorrent removes real geometry keys' ((-not $qbAfter.Contains('@ByteArray(123)')) -and (-not $qbAfter.Contains('@ByteArray(456)'))) $qbAfter

    # Electron exclusions & junction protection
    $realElectronDir = Join-Path $env:LocalAppData 'RealElectronApp'
    $tempDir = Join-Path $env:LocalAppData 'Temp\SomeTemp'
    $pkgDir = Join-Path $env:LocalAppData 'Packages\SomePkg'
    $outsideDir = Join-Path $p2Temp 'outside-target'
    $junctionDir = Join-Path $env:AppData 'LinkedWorkspace'
    foreach ($d in @($realElectronDir, $tempDir, $pkgDir, $outsideDir)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    $realFile = Join-Path $realElectronDir 'window-state.json'
    $tempFile = Join-Path $tempDir 'window-state.json'
    $pkgFile = Join-Path $pkgDir 'window-state.json'
    $outsideFile = Join-Path $outsideDir 'window-state.json'
    [System.IO.File]::WriteAllText($realFile, '{"w":1}')
    [System.IO.File]::WriteAllText($tempFile, '{"w":2}')
    [System.IO.File]::WriteAllText($pkgFile, '{"w":3}')
    [System.IO.File]::WriteAllText($outsideFile, '{"w":4}')
    Assert-True 'Test-IsReparseDirectory detects reparse attribute' (Test-IsReparseDirectory -DirectoryInfo ([pscustomobject]@{ Attributes = ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint) })) ''
    Assert-True 'Test-IsReparseDirectory allows normal directory' (-not (Test-IsReparseDirectory -DirectoryInfo ([pscustomobject]@{ Attributes = [System.IO.FileAttributes]::Directory }))) ''
    $junctionCreated = $false
    try {
        New-Item -ItemType Junction -Path $junctionDir -Value $outsideDir -ErrorAction Stop | Out-Null
        $junctionCreated = $true
    }
    catch {
        $junctionCreated = $false
    }
    $elRes = Clear-ElectronWindowStateFiles
    Assert-True 'real LocalAppData electron state deleted' (-not (Test-Path -LiteralPath $realFile)) $realFile
    Assert-True 'LocalAppData Temp is excluded from electron scan' (Test-Path -LiteralPath $tempFile) $tempFile
    Assert-True 'LocalAppData Packages is excluded from electron scan' (Test-Path -LiteralPath $pkgFile) $pkgFile
    if ($junctionCreated) {
        Assert-True 'directory junction target is not traversed or deleted' (Test-Path -LiteralPath $outsideFile) $outsideFile
        [System.IO.Directory]::Delete($junctionDir)
    }

    # Atomic save preserves original file on locked destination and leaves no .tmp behind
    $atomicTarget = Join-Path $p2Temp 'atomic.json'
    [System.IO.File]::WriteAllText($atomicTarget, '{"keep":"intact"}')
    Save-Utf8NoBomWithBackup -FilePath $atomicTarget -Content '{"keep":"updated"}'
    Assert-Equal 'atomic save updates file' ([System.IO.File]::ReadAllText($atomicTarget)) '{"keep":"updated"}'
    $leftoverTmp = @(Get-ChildItem -LiteralPath $p2Temp -Filter '*.tmp' -Force)
    Assert-Equal 'atomic save leaves no temporary files' $leftoverTmp.Count 0
    $readLock = [System.IO.File]::Open($atomicTarget, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try {
        $threw = $false
        try {
            Save-Utf8NoBomWithBackup -FilePath $atomicTarget -Content '{"keep":"broken"}'
        }
        catch {
            $threw = $true
        }
        Assert-True 'atomic save throws when destination is locked' $threw ''
    }
    finally {
        $readLock.Dispose()
    }
    Assert-Equal 'locked destination is not truncated on failed atomic save' ([System.IO.File]::ReadAllText($atomicTarget)) '{"keep":"updated"}'
    $leftoverTmp2 = @(Get-ChildItem -LiteralPath $p2Temp -Filter '*.tmp' -Force)
    Assert-Equal 'failed atomic save cleans up temporary file' $leftoverTmp2.Count 0
}
finally {
    $env:AppData = $savedApp
    $env:LocalAppData = $savedLoc
    if (Test-Path -LiteralPath $p2Temp) {
        Remove-Item -LiteralPath $p2Temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host ("Passed: {0}  Failed: {1}" -f $passed, $failed)
if ($failed -gt 0) {
    exit 1
}
exit 0
