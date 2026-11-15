# Reset-WindowPositions

[English](README.md) | **简体中文**

一键重置 Windows 10/11 系统原生组件及主流桌面应用的窗口位置与尺寸记忆。

用于解决多显示器插拔、分辨率/DPI 缩放切换或异常退出后，窗口跑出屏幕可视区域、Microsoft Store 窗口尺寸异常卡死、资源管理器布局错乱等问题。

## 功能特性

- **系统原生与 ShellBags**：清理传统 Win32 窗口位置流、文件夹视图布局及任务栏还原坐标。
- **UWP / WinUI 3 现代应用**：通过挂载沙盒 `settings.dat` 精准擦除 `ApplicationView` 与 `Helium` 窗口边界记录，完整保留应用的账号登录状态与内部设置。
- **多显示器拓扑缓存**：重置 `GraphicsDrivers` 下的显示器连接、配置与 DPI 缩放记忆。
- **主流第三方桌面应用**：精准移除 JSON/INI 配置文件中的窗口坐标字段（修改前自动生成 `.bak` 备份，采用无 BOM 的纯 UTF-8 写入），不破坏书签、插件及下载任务：
  - Chromium 内核浏览器（Microsoft Edge、Google Chrome、Brave、Vivaldi）
  - Visual Studio Code
  - Windows Terminal
  - 通用 Electron 桌面应用（`window-state.json`、`bounds-info.json` 等）
  - qBittorrent

## 运行要求

- Windows 10 或 Windows 11
- PowerShell 5.1 或 PowerShell 7+
- **管理员权限**（用于访问 `HKLM` 注册表项及挂载 UWP 配置单元）

## 使用方法

1. 以**管理员身份**打开 PowerShell 或 Windows Terminal。
2. 若系统默认禁止运行本地脚本，先为当前会话临时放行执行策略：
   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process
   ```
3. 运行脚本（中文界面版 `Reset-WindowPositions_zh-CN.ps1` 或英文界面版 `Reset-WindowPositions.ps1`）：

```powershell
# 标准模式（运行前会提示确认）
.\Reset-WindowPositions_zh-CN.ps1

# 跳过确认提示直接执行
.\Reset-WindowPositions_zh-CN.ps1 -Force

# 仅清理系统原生窗口与 UWP 应用，不关闭浏览器和 VS Code
.\Reset-WindowPositions_zh-CN.ps1 -SkipThirdParty

# 仅修复 UWP / WinUI 3 应用（如 Microsoft Store）窗口异常
.\Reset-WindowPositions_zh-CN.ps1 -OnlyUWP
```

4. 执行完成后，建议**注销当前 Windows 账户或重启电脑**，以彻底清空桌面窗口管理器（DWM）的内存缓存。

## 注意事项

- 脚本运行第一步会强制终止 `explorer.exe`、浏览器、VS Code 及 qBittorrent 进程以防止内存中的旧坐标回写磁盘，执行前请务必保存未提交的代码与网页表单。
- 本脚本涉及修改 Windows 注册表与本地应用配置文件，请在理解脚本逻辑的前提下使用。

## License

[MIT License](LICENSE)
