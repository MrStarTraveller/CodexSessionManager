# Codex Session Manager

Windows session manager for Codex rollouts.

It helps you browse, organize, and clean up session files under `%USERPROFILE%\.codex\sessions` by grouping them by project folder.

## 中文版

### 功能

- 按项目分组 session，项目名来自每个 session 的 `cwd` 最后一级目录
- 进入项目后按时间倒序查看线程
- 支持安全删除、复制、移动 session 文件
- 复制会生成新的 session id；移动会保留原 session id，并批量修改 `cwd`
- 同时兼容 PowerShell 7 (`pwsh`) 和 Windows PowerShell
- 全程使用 UTF-8 读写，支持中文路径和中文标题
- 可在确认后自动关闭正在运行的 Codex 进程

### 文件说明

- `codex-session-manager.bat`：双击入口，负责切换到 UTF-8 并启动 PowerShell 脚本
- `codex-session-manager.ps1`：主逻辑脚本，负责 session 读取、分组、操作和诊断

### 使用方式

1. 将两个文件放在同一目录下。
2. 双击运行 `codex-session-manager.bat`。
3. 通过交互菜单管理 session。

### 注意事项

- 所有写操作都会先进行确认。
- 如果检测到 Codex 正在运行，确认后可以由工具自动关闭。
- 默认会话目录为 `%USERPROFILE%\.codex\sessions`。

## English

### Features

- Groups sessions by project, using the last folder in each session's `cwd`
- Sorts threads by time in descending order after entering a project
- Supports safe deletion, copying, and moving of session files
- Copy creates a new session id; move keeps the original session id and batch-updates `cwd`
- Works with both PowerShell 7 (`pwsh`) and Windows PowerShell
- Uses UTF-8 for all read/write operations, so Chinese paths and titles work correctly
- Can optionally close the running Codex process after confirmation

### Files

- `codex-session-manager.bat`: Double-click entry point. Switches to UTF-8 and launches the PowerShell script.
- `codex-session-manager.ps1`: Main logic for session discovery, grouping, actions, and diagnostics.

### Usage

1. Put both files in the same directory.
2. Double-click `codex-session-manager.bat`.
3. Manage sessions from the interactive menu.

### Notes

- All write operations ask for confirmation first.
- If Codex is detected as running, the tool can close it automatically after confirmation.
- The default session root is `%USERPROFILE%\.codex\sessions`.
