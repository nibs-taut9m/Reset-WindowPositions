# Reset-WindowPositions

[English](README.md) | **简体中文**

一键重置 Windows 10/11 系统原生组件、UWP / WinUI 3 应用及主流桌面应用的窗口位置与尺寸记忆。

用于解决多显示器插拔、分辨率/DPI 缩放切换或异常退出后，窗口跑出屏幕可视区域、Microsoft Store 窗口尺寸异常卡死、资源管理器布局错乱等问题。

## 功能特性

- **系统原生与 ShellBags**：清理传统 Win32 窗口位置流、文件夹视图布局及任务栏还原坐标。删除这些注册表项之前，脚本会用 `reg export` 把它们导出到脚本旁边新建的时间戳目录 `backups\<yyyyMMdd-HHmmss>\`（若该时间戳已存在，会追加 `-01`、`-02` 这类序号）。已有备份目录不会被覆盖。`Taskband\AuxilliaryPins` 中的任务栏固定项会保留。Streams / ShellBags 清理可能把桌面图标位置一并重置。
- **UWP / WinUI 3 应用与 Windows Terminal**：
  - **会话与 AppModel 视图缓存**：直接删除 `HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\SessionInfo\*\ApplicationViewManagement`，以及 `HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData` 下名为 `PersistedPickerData` 或 `PSR` 的精确子项（不导出注册表备份）。
  - **UWP 配置单元**：挂载每个程序包的 `Settings\settings.dat`，若存在 `LocalState\ApplicationView` 则将其删除。若存在 `SystemAppData\Helium\User.dat`，会单独挂载该配置单元，并且只删除与窗口相关的数据：名为 `ApplicationView` 的项，以及名为 `iWindowPos*` 的项或值。脚本不会删除整个配置单元。传给 `reg` 的路径是独立参数。每个配置单元文件使用各自的临时 GUID 名称；某个配置单元无法卸载时，后续程序包仍使用各自的新名称。加载或查询出现 `Access is denied` / `拒绝访问`、共享冲突等情况时，按“使用中”跳过，而不记为硬失败。汇总会报告已尝试、已加载、已清理以及已跳过（使用中或失败）的程序包数量。
  - **Windows Terminal** 正式版（`Microsoft.WindowsTerminal_8wekyb3d8bbwe`）和预览版（`Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe`）：在 UWP 阶段执行（因此指定 `-OnlyUWP` 或 `-SkipThirdParty` 时也会处理）。能安全编辑时，删除 `settings.json` 根上的 `initialPosition`，以及 `state.json` 和 `elevated-state.json` 的 `persistedWindowLayouts` 中的 `initialPosition` 和 `initialSize`。`dismissedMessages`、标签布局等其他状态会保留。JSONC 无法安全编辑时会跳过并报告。
- **多显示器拓扑缓存（可选）**：`-ResetDisplayTopology` 会先导出，再清除 `GraphicsDrivers\Configuration`、`Connectivity` 和 `ScaleFactors` 下的子项。未加上该开关时不会执行，与 `-OnlyUWP` 一起使用时也不会执行。
- **第三方桌面应用**（指定 `-SkipThirdParty` 或 `-OnlyUWP` 时跳过）：从 JSON、JSONC 和 INI 文本中删除指定的窗口位置属性，其余内容保持原样，包括注释、键顺序和无关的值。只有在同名 `.bak` 还不存在时，才会在原文件旁创建备份，并通过同目录临时文件以无 BOM 的 UTF-8 原子替换写回。
  - Chromium 浏览器：Microsoft Edge、Google Chrome、Brave、Vivaldi、Opera 和 Opera GX。只删除 `browser.window_placement`、`browser.window_placement_popup` 和 `browser.app_window_placement`。只有在同一次运行会修改 Opera 配置时，才会关闭 Opera。
  - Visual Studio Code：`%APPDATA%\Code\User\globalStorage\storage.json` 中的 `windowsState`。
  - 通用 Electron 应用：`%APPDATA%`（Roaming）和 `%LOCALAPPDATA%`（Local，跳过 `Temp` 与 `Packages`）下最多三层目录中的 `window-state.json`、`bounds-info.json`、`window-state-main.json` 和 `.window-state.json`（不跟随目录软链接或联接点）。先按同样的一次性规则复制为 `.bak`，再删除原文件。脚本不会自动关闭通用的 Electron 应用进程。
  - qBittorrent：`%APPDATA%\qBittorrent\qBittorrent.ini` 中键名以 `Geometry` 结尾的配置项（保留注释以及仅在值中包含 `Geometry=` 的无关配置）。

## 运行要求

- Windows 10 或 Windows 11
- PowerShell 5.1 或 PowerShell 7+
- **管理员权限**（用于修改 `HKLM\...\Winlogon\AutoRestartShell`、挂载 UWP 配置单元，以及在指定开关时修改 `HKLM` 中的 GraphicsDrivers 项）

## 使用方法

1. 以**管理员身份**打开 PowerShell 或 Windows Terminal。
2. 若系统默认禁止运行本地脚本，先为当前会话临时放行执行策略：
   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process
   ```
3. 运行脚本（中文界面版 `Reset-WindowPositions_zh-CN.ps1` 或英文界面版 `Reset-WindowPositions.ps1`）：

```powershell
# 标准模式。执行前会确认。默认不重置显示器拓扑。
.\Reset-WindowPositions_zh-CN.ps1

# 跳过确认提示
.\Reset-WindowPositions_zh-CN.ps1 -Force

# 只处理 Windows 原生组件、UWP 应用和 Windows Terminal。
# 浏览器、VS Code、Electron 窗口状态文件和 qBittorrent 会被跳过并保持打开。
.\Reset-WindowPositions_zh-CN.ps1 -SkipThirdParty

# 只处理 UWP 配置单元、会话视图缓存和 Windows Terminal 状态。
# 不会停止或启动资源管理器。
.\Reset-WindowPositions_zh-CN.ps1 -OnlyUWP

# 同时导出并清除 GraphicsDrivers 拓扑缓存。与 -OnlyUWP 一起使用时会被忽略。
.\Reset-WindowPositions_zh-CN.ps1 -ResetDisplayTopology
```

4. 执行完成后，建议**注销当前 Windows 账户或重启电脑**，以清空桌面窗口管理器（DWM）的内存缓存。

## 注意事项

- 确认提示只描述当前开关组合真正会关闭的进程。`-OnlyUWP` 和 `-SkipThirdParty` 不会声称浏览器和 VS Code 将被关闭。
- 除 `-OnlyUWP` 外，脚本会读取 `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\AutoRestartShell`，把它设为 `0`，停止当前 Windows 会话中的 `explorer.exe`，并等待当前会话的资源管理器真正退出（若它又启动会再次停止）。资源管理器仍在运行时不会删除 ShellBags。`finally` 会把 `AutoRestartShell` 恢复为原值，并且只在当前会话没有运行资源管理器时才启动它。后面的步骤即使失败，这个恢复仍会执行。其他目标进程的关闭同样仅限当前会话。
- 如果脚本运行在 Windows Terminal 内（已设置 `WT_SESSION`），不会停止 `WindowsTerminal` 和 `OpenConsole`。已打开的终端窗口可能在退出时把窗口状态写回去。否则会在编辑 Terminal 状态文件之前停止这些进程。
- 脚本结束时会统计成功、跳过和失败的步骤。有步骤被跳过或失败时，不会显示“已全部成功”。这里的“跳过”也包括按设计未执行的项（例如未加 `-ResetDisplayTopology` 时的显示器拓扑、加了 `-SkipThirdParty` 时的第三方清理）、未找到的文件，以及因 `WT_SESSION` 而保留的 Windows Terminal。任一失败时，脚本的进程退出码为 `1`。
- 本脚本会修改 Windows 注册表和本地应用配置，请在理解脚本逻辑后使用。

## 测试

`tests\Remove-JsoncProperties.Tests.ps1` 和 `tests\fixtures\` 覆盖了 JSON/JSONC 编辑、中英文脚本一致性、UWP/Helium 辅助函数、备份与文件占用检测以及各类桌面应用清理逻辑。

在 PowerShell 7 中运行：

```powershell
pwsh -NoProfile -File .\tests\Remove-JsoncProperties.Tests.ps1
```

在 Windows PowerShell 5.1 中运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Remove-JsoncProperties.Tests.ps1
```

## License

[MIT License](LICENSE)
