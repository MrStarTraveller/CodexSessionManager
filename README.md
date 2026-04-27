# Codex Session Manager

Windows session manager for Codex rollouts.

It helps you browse, organize, and clean up session files under `%USERPROFILE%\.codex\sessions` by grouping them by project folder.

## Features

- Group sessions by project name, derived from the last folder in each session's `cwd`
- Sort threads by time in descending order after entering a project
- Delete, copy, or move session files safely
- Copy creates a new session id; move keeps the original session id and batch-updates `cwd`
- Works with both PowerShell 7 (`pwsh`) and Windows PowerShell
- Uses UTF-8 for read/write so Chinese paths and titles work correctly
- Supports optional auto-close of the running Codex process after confirmation

## Files

- `codex-session-manager.bat`: Double-click entry point. Switches to UTF-8 and launches the PowerShell script.
- `codex-session-manager.ps1`: Main logic for session discovery, grouping, actions, and diagnostics.

## Usage

1. Put both files in the same directory.
2. Double-click `codex-session-manager.bat`.
3. Manage sessions from the interactive menu.

## Notes

- Write operations always ask for confirmation.
- If Codex is detected as running, the tool can close it automatically after you confirm.
- The default session root is `%USERPROFILE%\.codex\sessions`.
