# Reset-WindowPositions

**English** | [简体中文](README_zh-CN.md)

A PowerShell utility to reset saved window positions and sizes across Windows 10/11 native components, UWP / WinUI 3 apps, and major desktop applications.

Designed to fix off-screen windows, stuck Microsoft Store window sizes, and broken File Explorer layouts caused by external monitor hot-plugging, DPI scaling changes, or improper shutdowns.

## Features

- **Windows Shell & ShellBags**: Clears legacy Win32 window placement streams, folder view layouts, and taskbar restore coordinates. Before those keys are deleted, the script exports them with `reg export` into a new timestamped folder next to the script, `backups\<yyyyMMdd-HHmmss>\` (a numeric suffix such as `-01` is added if that stamp already exists). Existing backup folders are not overwritten. Pinned taskbar items under `Taskband\AuxilliaryPins` are left alone. Desktop icon positions can be reset as a side effect of the Streams / ShellBags cleanup.
- **UWP / WinUI 3 apps & Windows Terminal**:
  - **Session & AppModel view caches**: Deletes `HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\SessionInfo\*\ApplicationViewManagement` and exact `PersistedPickerData` / `PSR` subkeys under `HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData` (cleared directly without a registry export).
  - **UWP hives**: Mounts each package `Settings\settings.dat` and deletes `LocalState\ApplicationView` if present. When `SystemAppData\Helium\User.dat` is present, that hive is mounted separately and only window-related data is removed: keys named `ApplicationView`, and keys or values named `iWindowPos*`. The script does not delete an entire hive. Hive paths passed to `reg` are separate arguments. Each hive gets its own temporary GUID hive name; if a hive cannot be unloaded, later packages still use their own names. Load or query failures such as `Access is denied` / sharing violations are reported as in-use skips rather than hard failures. The summary reports how many packages were attempted, loaded, cleaned, or skipped (in use or failed).
  - **Windows Terminal** stable (`Microsoft.WindowsTerminal_8wekyb3d8bbwe`) and preview (`Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe`): Runs in the UWP step (so it is also included under `-OnlyUWP` and `-SkipThirdParty`). Removes `initialPosition` at the root of `settings.json` when it can be edited safely, and `initialPosition` / `initialSize` inside `persistedWindowLayouts` in `state.json` and `elevated-state.json`. Other state, including `dismissedMessages` and tab layouts, is kept. If a JSONC file cannot be edited safely, it is skipped and reported.
- **Multi-monitor topology cache (opt-in)**: `-ResetDisplayTopology` exports and then clears the subkeys under `GraphicsDrivers\Configuration`, `Connectivity`, and `ScaleFactors`. This does not run unless the switch is present, and it does not run together with `-OnlyUWP`.
- **Third-party desktop applications** (skipped when `-SkipThirdParty` or `-OnlyUWP` is set): Removes specific window-placement properties from JSON, JSONC, and INI text. The rest of the file is preserved, including comments, key order, and unrelated values. A `.bak` copy is created beside the file only when that `.bak` does not already exist, and the updated file is written atomically via a same-directory temporary file as UTF-8 without a BOM.
  - Chromium browsers: Microsoft Edge, Google Chrome, Brave, Vivaldi, Opera, and Opera GX. Only `browser.window_placement`, `browser.window_placement_popup`, and `browser.app_window_placement` are removed. Opera is closed only in the same mode that edits its preferences.
  - Visual Studio Code: `windowsState` in `%APPDATA%\Code\User\globalStorage\storage.json`.
  - Generic Electron apps: `window-state.json`, `bounds-info.json`, `window-state-main.json`, and `.window-state.json` under `%APPDATA%` (Roaming) and `%LOCALAPPDATA%` (Local, excluding `Temp` and `Packages`), up to three directory levels down without following directory junctions or symlinks. Each file is copied to `.bak` first, under the same one-time backup rule, and then deleted. Generic Electron app processes are not closed automatically.
  - qBittorrent: INI keys ending with `Geometry` in `%APPDATA%\qBittorrent\qBittorrent.ini` (comments and values that merely contain `Geometry=` are preserved).

## Requirements

- Windows 10 or Windows 11
- PowerShell 5.1 or PowerShell 7+
- **Administrator privileges** (required to change `HKLM\...\Winlogon\AutoRestartShell`, mount UWP hives, and, when requested, edit `HKLM` GraphicsDrivers keys)

## Usage

1. Open PowerShell or Windows Terminal **as Administrator**.
2. If local script execution is restricted, allow scripts for the current session:
   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process
   ```
3. Run the script (`Reset-WindowPositions.ps1` for English or `Reset-WindowPositions_zh-CN.ps1` for Simplified Chinese):

```powershell
# Standard mode. Prompts before closing apps. Does not reset display topology.
.\Reset-WindowPositions.ps1

# Skip the confirmation prompt
.\Reset-WindowPositions.ps1 -Force

# Native Windows components, UWP apps, and Windows Terminal only.
# Browsers, VS Code, Electron window-state files, and qBittorrent are skipped and stay open.
.\Reset-WindowPositions.ps1 -SkipThirdParty

# UWP hives, session view caches, and Windows Terminal state only.
# Explorer is not stopped or started.
.\Reset-WindowPositions.ps1 -OnlyUWP

# Also export and clear GraphicsDrivers topology caches. Ignored with -OnlyUWP.
.\Reset-WindowPositions.ps1 -ResetDisplayTopology
```

4. **Sign out of Windows or reboot** afterward to clear residual Desktop Window Manager (DWM) in-memory caches.

## Notes

- The confirmation text lists only the processes that this combination of switches will close. `-OnlyUWP` and `-SkipThirdParty` do not claim that browsers and VS Code will be closed.
- Outside `-OnlyUWP`, the script reads `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\AutoRestartShell`, sets it to `0`, stops `explorer.exe` in the current Windows session, and waits until that session's Explorer process is actually gone (stopping it again if it returns). ShellBags are not deleted while Explorer is still running. A `finally` block restores the original `AutoRestartShell` value and starts Explorer only when it is not already running in the current session, including when a later step fails. Target process termination is likewise scoped to the current session.
- If the script is running inside Windows Terminal (`WT_SESSION` is set), `WindowsTerminal` and `OpenConsole` are not stopped. Open Terminal windows may write their window state back when they exit. Otherwise those processes are stopped before the Terminal state files are edited.
- The script ends with a count of succeeded, skipped, and failed steps. It does not report that the reset completed successfully when work was skipped or failed. Skipped includes intentional non-ops (for example display topology when `-ResetDisplayTopology` was not passed, or third-party cleanup when `-SkipThirdParty` was set), files not found, and items left alone such as Windows Terminal while `WT_SESSION` is set. The process exit code is `1` when any step failed.
- Review the script before running it in production environments.

## Tests

`tests\Remove-JsoncProperties.Tests.ps1` and `tests\fixtures\` cover JSON/JSONC edits, English/Chinese script parity, UWP/Helium helpers, backup and file-lock helpers, and desktop app cleanup helpers.

On PowerShell 7:

```powershell
pwsh -NoProfile -File .\tests\Remove-JsoncProperties.Tests.ps1
```

On Windows PowerShell 5.1:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Remove-JsoncProperties.Tests.ps1
```

## License

[MIT License](LICENSE)
