# Reset-WindowPositions

**English** | [简体中文](README_zh-CN.md)

A PowerShell utility to reset saved window positions and sizes across Windows 10/11 native components, UWP / WinUI 3 apps, multi-monitor setups, and major desktop applications.

Designed to fix off-screen windows, stuck Microsoft Store window sizes, and broken File Explorer layouts caused by external monitor hot-plugging, DPI scaling changes, or improper shutdowns.

## Features

- **Windows Shell & ShellBags**: Clears legacy Win32 window placement streams, folder view layouts, and taskbar restore coordinates.
- **UWP / WinUI 3 Modern Apps**: Mounts sandbox `settings.dat` hives to erase `ApplicationView` and `Helium` window bounds while preserving account logins and app settings.
- **Multi-Monitor Topology Cache**: Resets monitor connectivity, configuration, and DPI scale factor position memory under `GraphicsDrivers`.
- **Major Desktop Applications**: Surgically removes window placement keys from JSON/INI configs (automatically creates `.bak` backups and writes UTF-8 without BOM), leaving bookmarks, extensions, and tasks intact:
  - Chromium-based browsers (Microsoft Edge, Google Chrome, Brave, Vivaldi)
  - Visual Studio Code
  - Windows Terminal
  - Generic Electron apps (`window-state.json`, `bounds-info.json`, etc.)
  - qBittorrent

## Requirements

- Windows 10 or Windows 11
- PowerShell 5.1 or PowerShell 7+
- **Administrator privileges** (required to modify `HKLM` registry keys and mount UWP registry hives)

## Usage

1. Open PowerShell or Windows Terminal **as Administrator**.
2. If local script execution is restricted, allow scripts for the current session:
   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process
   ```
3. Run the script (`Reset-WindowPositions.ps1` for English or `Reset-WindowPositions_zh-CN.ps1` for Simplified Chinese):

```powershell
# Standard mode (prompts for confirmation before closing apps)
.\Reset-WindowPositions.ps1

# Skip confirmation prompt
.\Reset-WindowPositions.ps1 -Force

# Reset only native Windows components and UWP apps (keeps browsers and VS Code open)
.\Reset-WindowPositions.ps1 -SkipThirdParty

# Reset only UWP / WinUI 3 apps (e.g., Microsoft Store)
.\Reset-WindowPositions.ps1 -OnlyUWP
```

4. **Sign out of Windows or reboot** afterward to clear residual Desktop Window Manager (DWM) in-memory caches.

## Notes

- Step 1 forcefully terminates `explorer.exe`, browsers, VS Code, and qBittorrent to prevent in-memory window coordinates from overwriting disk upon exit. Save all open work beforehand.
- Review the script before running it in production environments.

## License

[MIT License](LICENSE)
