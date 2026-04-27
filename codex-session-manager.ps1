[CmdletBinding()]
param(
    [switch]$NoPause,
    [switch]$AutoCloseCodex
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$PSDefaultParameterValues['Out-File:Encoding'] = 'utf8'

$script:SessionsRoot = Join-Path $env:USERPROFILE '.codex\sessions'
$script:TitleMaxLength = 40
$script:LastStatusLength = 0
$script:SessionReadDiagnostics = [ordered]@{
    RolloutFileCount      = 0
    IndexedSessionCount   = 0
    ParsedSessionCount    = 0
    InvalidJsonCount      = 0
    MissingMetaCount      = 0
    MissingCwdCount       = 0
    EmptyFileCount        = 0
    ReadFailureCount      = 0
    IndexReadError        = ''
    FileScanError         = ''
    Examples             = New-Object System.Collections.Generic.List[string]
}

function Reset-SessionReadDiagnostics {
    $script:SessionReadDiagnostics.RolloutFileCount = 0
    $script:SessionReadDiagnostics.IndexedSessionCount = 0
    $script:SessionReadDiagnostics.ParsedSessionCount = 0
    $script:SessionReadDiagnostics.InvalidJsonCount = 0
    $script:SessionReadDiagnostics.MissingMetaCount = 0
    $script:SessionReadDiagnostics.MissingCwdCount = 0
    $script:SessionReadDiagnostics.EmptyFileCount = 0
    $script:SessionReadDiagnostics.ReadFailureCount = 0
    $script:SessionReadDiagnostics.IndexReadError = ''
    $script:SessionReadDiagnostics.FileScanError = ''
    $script:SessionReadDiagnostics.Examples.Clear()
}

function Add-SessionReadIssue {
    param(
        [Parameter(Mandatory)]
        [string]$Message
    )

    if ($script:SessionReadDiagnostics.Examples.Count -lt 5) {
        $script:SessionReadDiagnostics.Examples.Add($Message)
    }
}

function Show-SessionReadDiagnostics {
    $diag = $script:SessionReadDiagnostics
    Write-Host ''
    Write-Host '诊断信息：' -ForegroundColor DarkCyan
    Write-Host ("会话目录：{0}" -f $script:SessionsRoot)
    Write-Host ("rollout 文件数：{0}" -f $diag.RolloutFileCount)
    Write-Host ("索引读取数量：{0}" -f $diag.IndexedSessionCount)
    Write-Host ("文件解析成功数量：{0}" -f $diag.ParsedSessionCount)

    if ($diag.IndexReadError) {
        Write-Host ("索引读取异常：{0}" -f $diag.IndexReadError) -ForegroundColor Yellow
    }
    if ($diag.FileScanError) {
        Write-Host ("文件扫描异常：{0}" -f $diag.FileScanError) -ForegroundColor Yellow
    }
    if ($diag.RolloutFileCount -gt 0 -and $diag.ParsedSessionCount -eq 0) {
        Write-Host ("解析失败统计：空文件 {0}，JSON 无法解析 {1}，缺少 session_meta {2}，缺少 cwd {3}，读取失败 {4}" -f $diag.EmptyFileCount, $diag.InvalidJsonCount, $diag.MissingMetaCount, $diag.MissingCwdCount, $diag.ReadFailureCount) -ForegroundColor Yellow
    }
    foreach ($example in $diag.Examples) {
        Write-Host ("- {0}" -f $example) -ForegroundColor DarkYellow
    }
}

function Get-TimestampFromFileName {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath
    )

    $fileName = [IO.Path]::GetFileNameWithoutExtension($FilePath)
    if ($fileName -match '^rollout-(\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2})-') {
        $raw = $matches[1]
        try {
            return [datetime]::ParseExact(
                $raw,
                'yyyy-MM-ddTHH-mm-ss',
                [System.Globalization.CultureInfo]::InvariantCulture
            )
        }
        catch {
            return $null
        }
    }

    return $null
}

function Get-UnixEpoch {
    return [DateTimeOffset]::Parse(
        '1970-01-01T00:00:00Z',
        [System.Globalization.CultureInfo]::InvariantCulture
    )
}

function ConvertFrom-UnixSecondsToLocalDateTime {
    param(
        [Parameter(Mandatory)]
        [int64]$Seconds
    )

    return (Get-UnixEpoch).AddSeconds($Seconds).LocalDateTime
}

function ConvertTo-UnixSeconds {
    param(
        [Parameter(Mandatory)]
        [DateTimeOffset]$Value
    )

    $delta = $Value.ToUniversalTime() - (Get-UnixEpoch)
    return [int64][Math]::Floor($delta.TotalSeconds)
}

function ConvertTo-UnixMilliseconds {
    param(
        [Parameter(Mandatory)]
        [DateTimeOffset]$Value
    )

    $delta = $Value.ToUniversalTime() - (Get-UnixEpoch)
    return [int64][Math]::Floor($delta.TotalMilliseconds)
}

function Pause-IfNeeded {
    param(
        [string]$Prompt = '按任意键继续'
    )

    if (-not $NoPause) {
        Write-Host ''
        Write-Host $Prompt -ForegroundColor DarkGray
        try {
            [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
        }
        catch {
            [void](Read-Host)
        }
    }
}

function Reset-StatusLine {
    if ($script:LastStatusLength -gt 0) {
        try {
            Write-Host ("`r" + (' ' * $script:LastStatusLength) + "`r") -NoNewline
        }
        catch {
        }
        $script:LastStatusLength = 0
    }
}

function Show-StatusLine {
    param(
        [Parameter(Mandatory)]
        [string]$Message
    )

    try {
        $text = "`r$Message"
        if ($script:LastStatusLength -gt $Message.Length) {
            $text += (' ' * ($script:LastStatusLength - $Message.Length))
        }
        Write-Host $text -NoNewline
        $script:LastStatusLength = $Message.Length
    }
    catch {
        Write-Host $Message
    }
}

function Show-Header {
    param(
        [string]$Title
    )

    try {
        Clear-Host
    }
    catch {
        Write-Host ''
    }
    Write-Host '========================================' -ForegroundColor Cyan
    Write-Host " $Title" -ForegroundColor Cyan
    Write-Host '========================================' -ForegroundColor Cyan
    Write-Host "会话目录：$script:SessionsRoot"
    Write-Host ''
    Reset-StatusLine
}

function Ensure-SessionsRootExists {
    try {
        $exists = Test-Path -LiteralPath $script:SessionsRoot -PathType Container -ErrorAction Stop
    }
    catch {
        Show-Header 'Codex Session 管理工具'
        Write-Host '检查 Codex 会话目录时发生异常。' -ForegroundColor Red
        Write-Host "当前解析路径：$script:SessionsRoot"
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        return $false
    }

    if (-not $exists) {
        Show-Header 'Codex Session 管理工具'
        Write-Host '未找到 Codex 会话目录。' -ForegroundColor Red
        Write-Host "当前解析路径：$script:SessionsRoot"
        Write-Host '请先启动并使用一次 Codex，确认 .codex\sessions 目录已生成。' -ForegroundColor Yellow
        return $false
    }

    return $true
}

function Get-CodexProcesses {
    foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
        $matched = $false

        if ($process.ProcessName -match '^(Codex|codex)$') {
            $matched = $true
        }

        if (-not $matched) {
            try {
                if ($process.Path -and $process.Path -match 'OpenAI\.Codex') {
                    $matched = $true
                }
            }
            catch {
            }
        }

        if (-not $matched) {
            try {
                if ($process.MainWindowTitle -and $process.MainWindowTitle -match 'Codex') {
                    $matched = $true
                }
            }
            catch {
            }
        }

        if ($matched) {
            $process
        }
    }
}

function Get-CurrentProcessAncestorIds {
    $ids = @{}
    $currentId = $PID

    while ($currentId) {
        $ids[[int]$currentId] = $true
        try {
            if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
                $processInfo = Get-CimInstance Win32_Process -Filter "ProcessId=$currentId" -ErrorAction Stop
            }
            else {
                $processInfo = Get-WmiObject Win32_Process -Filter "ProcessId=$currentId" -ErrorAction Stop
            }
            $parentId = [int]$processInfo.ParentProcessId
        }
        catch {
            break
        }

        if ($parentId -le 0 -or $ids.ContainsKey($parentId)) {
            break
        }

        $currentId = $parentId
    }

    return $ids
}

function Stop-CodexProcessesForWrite {
    param(
        [Parameter(Mandatory)]
        [object[]]$Processes
    )

    $protectedIds = Get-CurrentProcessAncestorIds
    $blocked = @($Processes | Where-Object { $protectedIds.ContainsKey([int]$_.Id) })
    $closable = @($Processes | Where-Object { -not $protectedIds.ContainsKey([int]$_.Id) })

    if ($blocked.Count -gt 0) {
        Write-Host '检测到当前工具运行在 CodeX 进程链内，不能自动关闭自身。' -ForegroundColor Yellow
        Write-Host '请从资源管理器或开始菜单单独运行 codex-session-manager.bat，再执行写操作。' -ForegroundColor Yellow
        return $false
    }

    foreach ($process in $closable) {
        try {
            Stop-Process -Id $process.Id -Force -ErrorAction Stop
        }
        catch {
            Write-Host ("关闭进程失败：{0} (PID {1})" -f $process.ProcessName, $process.Id) -ForegroundColor Red
            Write-Host $_.Exception.Message -ForegroundColor Yellow
            Pause-IfNeeded -Prompt '按任意键返回线程操作'
            return $false
        }
    }

    Start-Sleep -Milliseconds 800
    $remaining = @(Get-CodexProcesses)
    if ($remaining.Count -gt 0) {
        Write-Host '仍检测到 CodeX / Codex 进程，请完全退出后重试。' -ForegroundColor Yellow
        $remaining |
            Sort-Object ProcessName, Id |
            Format-Table ProcessName, Id, MainWindowTitle -AutoSize |
            Out-String |
            Write-Host
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return $false
    }

    return $true
}

function Assert-NoCodexProcessForWrite {
    param(
        [Parameter(Mandatory)]
        [string]$ActionName
    )

    $processes = @(Get-CodexProcesses)
    if ($processes.Count -eq 0) {
        return
    }

    Write-Host ''
    Write-Host "执行“$ActionName”前仍检测到 CodeX / Codex 进程，已停止本次写入。" -ForegroundColor Red
    Write-Host '请完全关闭 CodeX 后重新运行工具；否则 CodeX 会把 SQLite 索引回写成旧状态。' -ForegroundColor Yellow
    $processes |
        Sort-Object ProcessName, Id |
        Format-Table ProcessName, Id, MainWindowTitle -AutoSize |
        Out-String |
        Write-Host
    throw 'CodeX 仍在运行，未执行写入。'
}

function Assert-CodexClosed {
    $processes = @(Get-CodexProcesses)
    if ($processes.Count -gt 0) {
        Show-Header 'Codex Session 管理工具'
        Write-Host '检测到 CodeX / Codex 仍在运行，请先关闭后再执行操作。' -ForegroundColor Yellow
        Write-Host ''
        $processes |
            Sort-Object ProcessName, Id |
            Format-Table ProcessName, Id, MainWindowTitle -AutoSize |
            Out-String |
            Write-Host
        return $false
    }

    return $true
}

function Show-CodexRunningNotice {
    [void](Assert-CodexClosed)
    Pause-IfNeeded -Prompt '按任意键返回主菜单'
}

function Ensure-CodexClosedForWrite {
    param(
        [Parameter(Mandatory)]
        [string]$ActionName
    )

    $processes = @(Get-CodexProcesses)
    if ($processes.Count -eq 0) {
        return $true
    }

    if ($AutoCloseCodex) {
        if (-not (Stop-CodexProcessesForWrite -Processes $processes)) {
            return $false
        }

        Write-Host 'CodeX 已自动关闭，继续执行操作。' -ForegroundColor Green
        Start-Sleep -Milliseconds 400
        return $true
    }

    Show-Header "$ActionName 确认"
    Write-Host '检测到 CodeX / Codex 正在运行。' -ForegroundColor Yellow
    Write-Host "执行“$ActionName”前建议关闭 CodeX，避免会话文件占用或写入冲突。"
    Write-Host ''
    $processes |
        Sort-Object ProcessName, Id |
        Format-Table ProcessName, Id, MainWindowTitle -AutoSize |
        Out-String |
        Write-Host

    $confirm = Read-Host '是否继续，并由程序自动关闭 CodeX？输入 Y 确认'
    if ([string]::IsNullOrWhiteSpace($confirm) -or $confirm.Trim() -notmatch '^(Y|y)$') {
        Write-Host '已取消操作。' -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return $false
    }

    if (-not (Stop-CodexProcessesForWrite -Processes $processes)) {
        return $false
    }

    Write-Host 'CodeX 已关闭，继续执行操作。' -ForegroundColor Green
    Start-Sleep -Milliseconds 400
    return $true
}

function Get-TrimmedText {
    param(
        [AllowNull()]
        [string]$Text,
        [int]$MaxLength = $script:TitleMaxLength
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ''
    }

    $normalized = ($Text -replace '\s+', ' ').Trim()
    if ($normalized.Length -le $MaxLength) {
        return $normalized
    }

    return $normalized.Substring(0, $MaxLength) + '...'
}

function Convert-FromJsonLine {
    param(
        [string]$Line
    )

    try {
        if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('Depth')) {
            return $Line | ConvertFrom-Json -Depth 100
        }

        return $Line | ConvertFrom-Json
    }
    catch {
        return $null
    }
}

function ConvertTo-JsonCompat {
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [object]$Value,
        [int]$Depth = 2,
        [switch]$Compress
    )

    process {
        $command = Get-Command ConvertTo-Json -ErrorAction Stop
        $parameters = @{}
        if ($command.Parameters.ContainsKey('Depth')) {
            $parameters['Depth'] = $Depth
        }
        if ($Compress -and $command.Parameters.ContainsKey('Compress')) {
            $parameters['Compress'] = $true
        }

        return ($Value | ConvertTo-Json @parameters)
    }
}

function Convert-DisplayCwd {
    param(
        [Parameter(Mandatory)]
        [string]$Cwd
    )

    if ($Cwd.StartsWith('\\?\UNC\')) {
        return '\\' + $Cwd.Substring(8)
    }

    if ($Cwd.StartsWith('\\?\')) {
        return $Cwd.Substring(4)
    }

    return $Cwd
}

function Get-SessionInfo {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath
    )

    try {
        $lines = @(Get-Content -LiteralPath $FilePath -Encoding UTF8 -ErrorAction Stop)
    }
    catch {
        $script:SessionReadDiagnostics.ReadFailureCount++
        Add-SessionReadIssue -Message ("读取失败：{0}，原因：{1}" -f $FilePath, $_.Exception.Message)
        return $null
    }

    if ($lines.Count -eq 0) {
        $script:SessionReadDiagnostics.EmptyFileCount++
        Add-SessionReadIssue -Message ("空文件：{0}" -f $FilePath)
        return $null
    }

    $sessionMeta = $null
    $threadName = ''
    $firstUserMessage = ''
    $invalidJsonCount = 0

    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        $obj = Convert-FromJsonLine -Line $line
        if ($null -eq $obj) {
            $invalidJsonCount++
            continue
        }

        if ($obj.type -eq 'session_meta' -and $null -eq $sessionMeta) {
            $sessionMeta = $obj
            continue
        }

        if ($obj.type -eq 'event_msg' -and $obj.payload) {
            if ($obj.payload.type -eq 'thread_name_updated' -and $obj.payload.thread_name) {
                $threadName = [string]$obj.payload.thread_name
            }

            if (-not $firstUserMessage -and $obj.payload.type -eq 'user_message' -and $obj.payload.message) {
                $firstUserMessage = [string]$obj.payload.message
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($firstUserMessage)) {
        $python = Get-PythonLauncher
        if ($null -ne $python) {
            $tempPyPath = Join-Path $env:TEMP ('codex-first-user-' + [guid]::NewGuid().ToString() + '.py')
            $tempOutPath = Join-Path $env:TEMP ('codex-first-user-' + [guid]::NewGuid().ToString() + '.json')
            $pythonScript = @'
import json
import sys

file_path = sys.argv[1]
first_user_message = ""

with open(file_path, "r", encoding="utf-8") as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if obj.get("type") != "event_msg":
            continue
        payload = obj.get("payload") or {}
        if payload.get("type") == "user_message" and payload.get("message"):
            first_user_message = str(payload.get("message")).strip()
            break

with open(sys.argv[2], "w", encoding="utf-8", newline="") as f:
    json.dump({"first_user_message": first_user_message}, f, ensure_ascii=True, separators=(",", ":"))
'@
            try {
                [System.IO.File]::WriteAllText($tempPyPath, $pythonScript, (New-Object System.Text.UTF8Encoding($false)))
                & $python.File @($python.Args + @($tempPyPath, $FilePath, $tempOutPath))
                if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tempOutPath)) {
                    $fallback = ConvertFrom-Json (Get-Content -LiteralPath $tempOutPath -Raw -Encoding UTF8)
                    if ($fallback.first_user_message) {
                        $firstUserMessage = [string]$fallback.first_user_message
                    }
                }
            }
            catch {
            }
            finally {
                if (Test-Path -LiteralPath $tempPyPath) {
                    Remove-Item -LiteralPath $tempPyPath -Force -ErrorAction SilentlyContinue
                }
                if (Test-Path -LiteralPath $tempOutPath) {
                    Remove-Item -LiteralPath $tempOutPath -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    if ($null -eq $sessionMeta -or -not $sessionMeta.payload -or -not $sessionMeta.payload.cwd) {
        if ($invalidJsonCount -gt 0) {
            $script:SessionReadDiagnostics.InvalidJsonCount += $invalidJsonCount
            Add-SessionReadIssue -Message ("JSON 解析失败：{0}，失败行数：{1}" -f $FilePath, $invalidJsonCount)
        }
        elseif ($null -eq $sessionMeta -or -not $sessionMeta.payload) {
            $script:SessionReadDiagnostics.MissingMetaCount++
            Add-SessionReadIssue -Message ("缺少 session_meta：{0}" -f $FilePath)
        }
        else {
            $script:SessionReadDiagnostics.MissingCwdCount++
            Add-SessionReadIssue -Message ("session_meta 缺少 payload.cwd：{0}" -f $FilePath)
        }
        return $null
    }

    $cwd = [string]$sessionMeta.payload.cwd
    $projectName = Split-Path -Path $cwd -Leaf
    if ([string]::IsNullOrWhiteSpace($projectName)) {
        $projectName = $cwd
    }

    $timestamp = Get-TimestampFromFileName -FilePath $FilePath

    if ($null -eq $timestamp -and $sessionMeta.payload.timestamp) {
        try {
            $timestamp = [DateTimeOffset]::Parse(
                [string]$sessionMeta.payload.timestamp,
                [System.Globalization.CultureInfo]::InvariantCulture
            ).LocalDateTime
        }
        catch {
            $timestamp = $null
        }
    }

    if ($null -eq $timestamp) {
        $fileItem = Get-Item -LiteralPath $FilePath -ErrorAction Stop
        $timestamp = [datetime]$fileItem.LastWriteTime
    }

    $title = if ($threadName) {
        $threadName
    }
    elseif ($firstUserMessage) {
        Get-TrimmedText -Text $firstUserMessage
    }
    else {
        [IO.Path]::GetFileNameWithoutExtension($FilePath)
    }

    [PSCustomObject]@{
        FilePath      = $FilePath
        FileName      = [IO.Path]::GetFileName($FilePath)
        SessionId     = [string]$sessionMeta.payload.id
        Cwd           = $cwd
        ProjectName   = $projectName
        DisplayTitle  = (Get-TrimmedText -Text $title)
        Timestamp     = $timestamp
        SortTicks     = $timestamp.Ticks
        TimestampText = $timestamp.ToString('yyyy-MM-dd HH:mm:ss')
    }
}

function Get-IndexedSessions {
    $python = Get-PythonLauncher
    if ($null -eq $python) {
        return @()
    }

    $stateDbPath = Join-Path $env:USERPROFILE '.codex\state_5.sqlite'
    if (-not (Test-Path -LiteralPath $stateDbPath -PathType Leaf)) {
        return @()
    }

    $pythonScript = @'
import json
import os
import sqlite3
import sys

db_path = sys.argv[1]
out_path = sys.argv[2]
con = sqlite3.connect(db_path)
con.row_factory = sqlite3.Row
cur = con.cursor()
cur.execute("""
SELECT id, rollout_path, cwd, title, updated_at, updated_at_ms, first_user_message
FROM threads
WHERE archived = 0
ORDER BY updated_at DESC, id DESC
""")
rows = cur.fetchall()
con.close()

with open(out_path, "w", encoding="utf-8", newline="") as f:
    for row in rows:
        rollout_path = row["rollout_path"]
        if not rollout_path or not os.path.exists(rollout_path):
            continue
        f.write(json.dumps({
            "SessionId": row["id"],
            "FilePath": rollout_path,
            "Cwd": row["cwd"],
            "Title": row["title"] or "",
            "UpdatedAt": row["updated_at"] or 0,
            "UpdatedAtMs": row["updated_at_ms"] or 0,
            "FirstUserMessage": row["first_user_message"] or ""
        }, ensure_ascii=True, separators=(",", ":")))
        f.write("\\n")
'@

    $tempPyPath = Join-Path $env:TEMP ('codex-index-read-' + [guid]::NewGuid().ToString() + '.py')
    $tempOutPath = Join-Path $env:TEMP ('codex-index-read-' + [guid]::NewGuid().ToString() + '.jsonl')
    try {
        [System.IO.File]::WriteAllText($tempPyPath, $pythonScript, (New-Object System.Text.UTF8Encoding($false)))
        $output = & $python.File @($python.Args + @($tempPyPath, $stateDbPath, $tempOutPath)) 2>&1
        if ($LASTEXITCODE -ne 0) {
            $script:SessionReadDiagnostics.IndexReadError = (($output | Out-String).Trim())
            return @()
        }
        if (-not (Test-Path -LiteralPath $tempOutPath -PathType Leaf)) {
            $script:SessionReadDiagnostics.IndexReadError = 'Python 索引读取完成，但未生成临时输出文件。'
            return @()
        }
        $jsonLines = @(Get-Content -LiteralPath $tempOutPath -Encoding UTF8 -ErrorAction Stop)
    }
    catch {
        $script:SessionReadDiagnostics.IndexReadError = $_.Exception.Message
        return @()
    }
    finally {
        if (Test-Path -LiteralPath $tempPyPath) {
            Remove-Item -LiteralPath $tempPyPath -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $tempOutPath) {
            Remove-Item -LiteralPath $tempOutPath -Force -ErrorAction SilentlyContinue
        }
    }

    $items = New-Object System.Collections.Generic.List[object]
    foreach ($line in @($jsonLines)) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        $obj = Convert-FromJsonLine -Line $line
        if ($null -eq $obj -or -not $obj.FilePath -or -not $obj.Cwd) {
            continue
        }

        $cwd = Convert-DisplayCwd -Cwd ([string]$obj.Cwd)
        $projectName = Split-Path -Path $cwd -Leaf
        if ([string]::IsNullOrWhiteSpace($projectName)) {
            $projectName = $cwd
        }

        $updatedAt = [int64]$obj.UpdatedAt
        if ($updatedAt -gt 0) {
            $timestamp = ConvertFrom-UnixSecondsToLocalDateTime -Seconds $updatedAt
        }
        else {
            $timestamp = Get-TimestampFromFileName -FilePath ([string]$obj.FilePath)
            if ($null -eq $timestamp) {
                $timestamp = (Get-Item -LiteralPath ([string]$obj.FilePath)).LastWriteTime
            }
        }

        $title = if (-not [string]::IsNullOrWhiteSpace([string]$obj.Title)) {
            [string]$obj.Title
        }
        elseif (-not [string]::IsNullOrWhiteSpace([string]$obj.FirstUserMessage)) {
            [string]$obj.FirstUserMessage
        }
        else {
            [IO.Path]::GetFileNameWithoutExtension([string]$obj.FilePath)
        }

        $items.Add([PSCustomObject]@{
            FilePath      = [string]$obj.FilePath
            FileName      = [IO.Path]::GetFileName([string]$obj.FilePath)
            SessionId     = [string]$obj.SessionId
            Cwd           = $cwd
            ProjectName   = $projectName
            DisplayTitle  = (Get-TrimmedText -Text $title)
            Timestamp     = $timestamp
            SortTicks     = $timestamp.Ticks
            TimestampText = $timestamp.ToString('yyyy-MM-dd HH:mm:ss')
        })
    }

    $script:SessionReadDiagnostics.IndexedSessionCount = $items.Count
    return @($items.ToArray())
}

function Get-AllSessions {
    Reset-SessionReadDiagnostics
    Show-StatusLine -Message '正在读取 CodeX 本地索引中...'
    $indexedSessions = @(Get-IndexedSessions)
    Reset-StatusLine
    if ($indexedSessions.Count -gt 0) {
        return $indexedSessions
    }

    try {
        $files = @(Get-ChildItem -LiteralPath $script:SessionsRoot -Recurse -Filter 'rollout-*.jsonl' -ErrorAction Stop |
            Where-Object { -not $_.PSIsContainer } |
            Sort-Object FullName)
    }
    catch {
        $script:SessionReadDiagnostics.FileScanError = $_.Exception.Message
        return @()
    }

    $items = New-Object System.Collections.Generic.List[object]
    $total = @($files).Count
    $script:SessionReadDiagnostics.RolloutFileCount = $total
    $index = 0
    if ($total -gt 0) {
        Show-StatusLine -Message ("正在读取 CodeX 项目列表中... 0/{0}" -f $total)
    }
    foreach ($file in $files) {
        $index++
        $info = Get-SessionInfo -FilePath $file.FullName
        if ($null -ne $info) {
            $items.Add($info)
        }
        if ($total -le 50 -or $index -eq $total -or ($index % 20) -eq 0) {
            Show-StatusLine -Message ("正在读取 CodeX 项目列表中... {0}/{1}" -f $index, $total)
        }
    }

    Reset-StatusLine
    $script:SessionReadDiagnostics.ParsedSessionCount = $items.Count
    return @($items.ToArray())
}

function Get-Projects {
    param(
        [object[]]$Sessions
    )

    if ($null -eq $Sessions -or $Sessions.Count -eq 0) {
        return @()
    }

    $grouped = $Sessions | Group-Object Cwd
    $projects = foreach ($group in $grouped) {
        $sample = $group.Group[0]
        $latestSession = $group.Group | Sort-Object @{ Expression = 'SortTicks'; Descending = $true }, @{ Expression = 'FileName'; Descending = $true } | Select-Object -First 1
        [PSCustomObject]@{
            Key          = [string]$group.Name
            Cwd          = [string]$group.Name
            ProjectName  = [string]$sample.ProjectName
            SessionCount = $group.Count
            LatestTicks  = [long]$latestSession.SortTicks
            LatestText   = [string]$latestSession.TimestampText
        }
    }

    $duplicateNames = $projects | Group-Object ProjectName | Where-Object Count -gt 1 | ForEach-Object Name
    $duplicateSet = @{}
    foreach ($name in $duplicateNames) {
        $duplicateSet[$name] = $true
    }

    $projects |
        Sort-Object @{ Expression = 'LatestTicks'; Descending = $true }, @{ Expression = 'ProjectName'; Descending = $false }, @{ Expression = 'Cwd'; Descending = $false } |
        ForEach-Object {
            $displayName = if ($duplicateSet.ContainsKey($_.ProjectName)) {
                "$($_.ProjectName) [$($_.Cwd)]"
            }
            else {
                $_.ProjectName
            }

            [PSCustomObject]@{
                Cwd          = $_.Cwd
                ProjectName  = $_.ProjectName
                DisplayName  = $displayName
                SessionCount = $_.SessionCount
                LatestTicks  = $_.LatestTicks
                LatestText   = $_.LatestText
            }
        }
}

function Read-MenuNumber {
    param(
        [string]$Prompt,
        [int]$Min,
        [int]$Max,
        [switch]$AllowZero
    )

    while ($true) {
        $rawInput = Read-Host $Prompt
        if ($null -eq $rawInput) {
            Write-Host '未读取到输入，请重新输入。' -ForegroundColor Yellow
            continue
        }

        $raw = $rawInput.Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) {
            Write-Host '输入不能为空，请重新输入。' -ForegroundColor Yellow
            continue
        }

        $value = 0
        if (-not [int]::TryParse($raw, [ref]$value)) {
            Write-Host '请输入有效编号。' -ForegroundColor Yellow
            continue
        }

        if ($AllowZero -and $value -eq 0) {
            return 0
        }

        if ($value -lt $Min -or $value -gt $Max) {
            Write-Host "请输入 $Min 到 $Max 之间的编号。" -ForegroundColor Yellow
            continue
        }

        return $value
    }
}

function Select-Project {
    param(
        [Parameter(Mandatory)]
        [object[]]$Projects,
        [string]$Title = '选择项目',
        [switch]$AllowBack
    )

    while ($true) {
        Show-Header $Title
        if ($Projects.Count -eq 0) {
            Write-Host '未找到任何项目。' -ForegroundColor Yellow
            return $null
        }

        for ($i = 0; $i -lt $Projects.Count; $i++) {
            $project = $Projects[$i]
            Write-Host ("{0,2}. {1}  [线程数: {2}]  [最近: {3}]" -f ($i + 1), $project.DisplayName, $project.SessionCount, $project.LatestText)
        }

        Write-Host ''
        if ($AllowBack) {
            if ($Title -eq '项目列表') {
                Write-Host ' 0. 关闭程序'
            }
            else {
                Write-Host ' 0. 返回上一级'
            }
        }

        $selection = Read-MenuNumber -Prompt '请输入项目编号' -Min 1 -Max $Projects.Count -AllowZero:$AllowBack
        if ($AllowBack -and $selection -eq 0) {
            return $null
        }

        return $Projects[$selection - 1]
    }
}

function Select-Session {
    param(
        [Parameter(Mandatory)]
        [object[]]$Sessions,
        [Parameter(Mandatory)]
        [object]$Project
    )

    $projectSessions = @($Sessions |
        Where-Object Cwd -eq $Project.Cwd |
        Sort-Object @{ Expression = 'SortTicks'; Descending = $true }, @{ Expression = 'FileName'; Descending = $true })

    while ($true) {
        Show-Header "线程列表 - $($Project.DisplayName)"
        if ($projectSessions.Count -eq 0) {
            Write-Host '当前项目下没有线程。' -ForegroundColor Yellow
            Pause-IfNeeded -Prompt '按任意键返回项目列表'
            return $null
        }

        for ($i = 0; $i -lt $projectSessions.Count; $i++) {
            $session = $projectSessions[$i]
            Write-Host ("{0,2}. [{1}] {2}" -f ($i + 1), $session.TimestampText, $session.DisplayTitle)
            Write-Host ("    文件: {0}" -f $session.FileName) -ForegroundColor DarkGray
        }

        Write-Host ''
        Write-Host ' 0. 返回项目列表'
        $selection = Read-MenuNumber -Prompt '请输入线程编号' -Min 1 -Max $projectSessions.Count -AllowZero
        if ($selection -eq 0) {
            return $null
        }

        return $projectSessions[$selection - 1]
    }
}

function Convert-SessionCwdOnly {
    param(
        [Parameter(Mandatory)]
        [string]$SourcePath,
        [Parameter(Mandatory)]
        [string]$SourceCwd,
        [Parameter(Mandatory)]
        [string]$TargetCwd
    )

    $sourceJson = ConvertTo-JsonCompat -Value $SourceCwd -Compress
    $targetJson = ConvertTo-JsonCompat -Value $TargetCwd -Compress
    $pattern = '("cwd"\s*:\s*)' + [regex]::Escape($sourceJson)
    $replacement = '${1}' + $targetJson

    $outputLines = New-Object System.Collections.Generic.List[string]
    try {
        $lines = @(Get-Content -LiteralPath $SourcePath -Encoding UTF8 -ErrorAction Stop)
    }
    catch {
        throw ("读取源 session 文件失败：{0}，原因：{1}" -f $SourcePath, $_.Exception.Message)
    }
    foreach ($line in $lines) {
        # 移动只需要调整 JSONL 中的 cwd 字段，保留其他字段和原始序列化格式，避免影响 CodeX 重建会话。
        $outputLines.Add(([regex]::Replace($line, $pattern, $replacement)))
    }

    return @($outputLines.ToArray())
}

function Convert-SessionForCopy {
    param(
        [Parameter(Mandatory)]
        [string]$SourcePath,
        [Parameter(Mandatory)]
        [string]$SourceCwd,
        [Parameter(Mandatory)]
        [string]$TargetCwd,
        [Parameter(Mandatory)]
        [string]$OldSessionId,
        [Parameter(Mandatory)]
        [string]$NewSessionId
    )

    $sourceCwdJson = ConvertTo-JsonCompat -Value $SourceCwd -Compress
    $targetCwdJson = ConvertTo-JsonCompat -Value $TargetCwd -Compress
    $cwdPattern = '("cwd"\s*:\s*)' + [regex]::Escape($sourceCwdJson)
    $cwdReplacement = '${1}' + $targetCwdJson

    $oldIdJson = ConvertTo-JsonCompat -Value $OldSessionId -Compress
    $newIdJson = ConvertTo-JsonCompat -Value $NewSessionId -Compress
    $idPattern = '("(?:id|thread_id)"\s*:\s*)' + [regex]::Escape($oldIdJson)
    $idReplacement = '${1}' + $newIdJson

    try {
        $lines = @(Get-Content -LiteralPath $SourcePath -Encoding UTF8 -ErrorAction Stop)
    }
    catch {
        throw ("读取源 session 文件失败：{0}，原因：{1}" -f $SourcePath, $_.Exception.Message)
    }
    $turnIdMap = @{}
    $turnIdPattern = '"turn_id"\s*:\s*"([^"]+)"'
    foreach ($line in $lines) {
        foreach ($match in [regex]::Matches($line, $turnIdPattern)) {
            $oldTurnId = [string]$match.Groups[1].Value
            if ([string]::IsNullOrWhiteSpace($oldTurnId) -or $turnIdMap.ContainsKey($oldTurnId)) {
                continue
            }

            $turnIdMap[$oldTurnId] = [guid]::NewGuid().ToString()
        }
    }

    $outputLines = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        # 复制只替换会影响 CodeX 归属和线程身份的字段，避免重写历史内容的 JSON 形态。
        $updated = [regex]::Replace($line, $cwdPattern, $cwdReplacement)
        $updated = [regex]::Replace($updated, $idPattern, $idReplacement)
        foreach ($oldTurnId in $turnIdMap.Keys) {
            $updated = $updated.Replace($oldTurnId, [string]$turnIdMap[$oldTurnId])
        }
        $outputLines.Add($updated)
    }

    return @($outputLines.ToArray())
}

function Test-SessionIdExists {
    param(
        [Parameter(Mandatory)]
        [string]$SessionId
    )

    $searchRoots = @($script:SessionsRoot, (Join-Path $env:USERPROFILE '.codex\archived_sessions'))
    foreach ($root in $searchRoots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
            continue
        }

        $matched = Get-ChildItem -LiteralPath $root -Recurse -Filter "*$SessionId.jsonl" -ErrorAction SilentlyContinue |
            Where-Object { -not $_.PSIsContainer } |
            Select-Object -First 1
        if ($null -ne $matched) {
            return $true
        }
    }

    return $false
}

function New-UniqueSessionId {
    for ($i = 0; $i -lt 20; $i++) {
        $candidate = [guid]::NewGuid().ToString()
        if (-not (Test-SessionIdExists -SessionId $candidate)) {
            return $candidate
        }
    }

    throw '连续生成 20 次 Session ID 都发生冲突，请稍后重试。'
}

function Write-Utf8FileSafely {
    param(
        [Parameter(Mandatory)]
        [string]$Path,
        [Parameter(Mandatory)]
        [string[]]$Lines
    )

    $directory = Split-Path -Path $Path -Parent
    try {
        if (-not (Test-Path -LiteralPath $directory -PathType Container -ErrorAction Stop)) {
            New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
        }
    }
    catch {
        throw ("创建目标目录失败：{0}，原因：{1}" -f $directory, $_.Exception.Message)
    }

    $backupPath = "$Path.bak"
    $hasOriginal = Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction SilentlyContinue
    if ($hasOriginal) {
        try {
            Copy-Item -LiteralPath $Path -Destination $backupPath -Force -ErrorAction Stop
        }
        catch {
            throw ("创建备份文件失败：{0} -> {1}，原因：{2}" -f $Path, $backupPath, $_.Exception.Message)
        }
    }

    try {
        $content = [string]::Join([Environment]::NewLine, $Lines)
        [System.IO.File]::WriteAllText($Path, $content, (New-Object System.Text.UTF8Encoding($false)))
    }
    catch {
        $writeError = $_.Exception.Message
        if ($hasOriginal -and (Test-Path -LiteralPath $backupPath)) {
            try {
                Move-Item -LiteralPath $backupPath -Destination $Path -Force -ErrorAction Stop
            }
            catch {
                throw ("写入失败且恢复备份失败：{0}，写入错误：{1}，恢复错误：{2}" -f $Path, $writeError, $_.Exception.Message)
            }
        }
        throw ("写入 UTF-8 文件失败：{0}，原因：{1}" -f $Path, $writeError)
    }

    if ($hasOriginal -and (Test-Path -LiteralPath $backupPath)) {
        try {
            Remove-Item -LiteralPath $backupPath -Force -ErrorAction Stop
        }
        catch {
            Write-Host ("写入已完成，但删除备份文件失败：{0}" -f $backupPath) -ForegroundColor Yellow
            Write-Host $_.Exception.Message -ForegroundColor DarkYellow
        }
    }
}

function Get-VerifiedSessionPlacement {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath,
        [Parameter(Mandatory)]
        [string]$ExpectedCwd
    )

    $info = Get-SessionInfo -FilePath $FilePath
    if ($null -eq $info) {
        return $null
    }

    if ($info.Cwd -ne $ExpectedCwd) {
        throw "文件写入后校验失败，当前归属项目为：$($info.Cwd)"
    }

    return $info
}

function Normalize-CodexDbCwd {
    param(
        [Parameter(Mandatory)]
        [string]$Cwd
    )

    if ($Cwd.StartsWith('\\?\')) {
        return $Cwd
    }

    if ($Cwd -match '^[A-Za-z]:\\') {
        return "\\?\$Cwd"
    }

    return $Cwd
}

function Get-SessionIndexPayload {
    param(
        [Parameter(Mandatory)]
        [string]$FilePath
    )

    try {
        $lines = @(Get-Content -LiteralPath $FilePath -Encoding UTF8 -ErrorAction Stop)
    }
    catch {
        throw ("读取 session 索引字段失败：{0}，原因：{1}" -f $FilePath, $_.Exception.Message)
    }
    if ($lines.Count -eq 0) {
        return $null
    }

    $sessionMeta = $null
    $title = ''
    $firstUserMessage = ''
    $approvalMode = $null
    $sandboxPolicyJson = $null
    $model = $null
    $reasoningEffort = $null

    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        $obj = Convert-FromJsonLine -Line $line
        if ($null -eq $obj) {
            continue
        }

        if ($obj.type -eq 'session_meta' -and $null -eq $sessionMeta) {
            $sessionMeta = $obj
            continue
        }

        if ($obj.type -eq 'turn_context' -and $obj.payload) {
            if ($obj.payload.approval_policy) {
                $approvalMode = [string]$obj.payload.approval_policy
            }
            if ($obj.payload.sandbox_policy) {
                $sandboxPolicyJson = ConvertTo-JsonCompat -Value $obj.payload.sandbox_policy -Depth 20 -Compress
            }
            if ($obj.payload.model) {
                $model = [string]$obj.payload.model
            }
            if ($obj.payload.effort) {
                $reasoningEffort = [string]$obj.payload.effort
            }
        }

        if ($obj.type -eq 'event_msg' -and $obj.payload) {
            if ($obj.payload.type -eq 'thread_name_updated' -and $obj.payload.thread_name) {
                $title = [string]$obj.payload.thread_name
            }

            if (-not $firstUserMessage -and $obj.payload.type -eq 'user_message' -and $obj.payload.message) {
                $firstUserMessage = ([string]$obj.payload.message).Trim()
            }
        }
    }

    if ($null -eq $sessionMeta -or -not $sessionMeta.payload) {
        return $null
    }

    $info = Get-SessionInfo -FilePath $FilePath
    if ($null -eq $info) {
        return $null
    }

    $timestamp = [DateTimeOffset]::ParseExact(
        $info.Timestamp.ToString('yyyy-MM-dd HH:mm:ss'),
        'yyyy-MM-dd HH:mm:ss',
        [System.Globalization.CultureInfo]::InvariantCulture
    )

    [PSCustomObject]@{
        SessionId        = [string]$sessionMeta.payload.id
        RolloutPath      = $FilePath
        CreatedAt        = ConvertTo-UnixSeconds -Value $timestamp
        UpdatedAt        = ConvertTo-UnixSeconds -Value ([DateTimeOffset](Get-Date))
        CreatedAtMs      = ConvertTo-UnixMilliseconds -Value ([DateTimeOffset]$info.Timestamp)
        UpdatedAtMs      = ConvertTo-UnixMilliseconds -Value ([DateTimeOffset](Get-Date))
        Source           = [string]$sessionMeta.payload.source
        ModelProvider    = [string]$sessionMeta.payload.model_provider
        Cwd              = (Normalize-CodexDbCwd -Cwd ([string]$sessionMeta.payload.cwd))
        Title            = [string]$info.DisplayTitle
        SandboxPolicy    = $sandboxPolicyJson
        ApprovalMode     = $approvalMode
        CliVersion       = [string]$sessionMeta.payload.cli_version
        FirstUserMessage = $firstUserMessage
        Model            = $model
        ReasoningEffort  = $reasoningEffort
        UpdatedAtIso     = ([DateTimeOffset](Get-Date)).ToString('o')
    }
}

function Get-PythonLauncher {
    foreach ($candidate in @(
        @{ File = 'python'; Args = @() },
        @{ File = 'py'; Args = @('-3') },
        @{ File = 'py'; Args = @() }
    )) {
        try {
            $null = & $candidate.File @($candidate.Args + @('--version')) 2>$null
            if ($LASTEXITCODE -eq 0) {
                return [PSCustomObject]$candidate
            }
        }
        catch {
        }
    }

    return $null
}

function Invoke-CodexIndexSync {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('upsert', 'delete')]
        [string]$Mode,
        [Parameter(Mandatory)]
        [string]$SessionId,
        [string]$FilePath
    )

    $python = Get-PythonLauncher
    if ($null -eq $python) {
        throw '未找到可用的 Python，无法同步 CodeX 本地索引。'
    }

    $stateDbPath = Join-Path $env:USERPROFILE '.codex\state_5.sqlite'
    $indexPath = Join-Path $env:USERPROFILE '.codex\session_index.jsonl'
    $logsDbPath = Join-Path $env:USERPROFILE '.codex\logs_2.sqlite'

    if ($Mode -eq 'upsert' -and [string]::IsNullOrWhiteSpace($FilePath)) {
        throw '同步索引时缺少 session 文件路径。'
    }

    $syncRequest = [PSCustomObject]@{
        mode       = $Mode
        db_path    = $stateDbPath
        logs_db_path = $logsDbPath
        index_path = $indexPath
        session_id = $SessionId
        file_path  = $FilePath
    }

    $json = ConvertTo-JsonCompat -Value $syncRequest -Depth 20 -Compress
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
    $pythonScript = @'
import base64
import datetime as dt
import json
import os
import re
import sqlite3
import sys

data = json.loads(base64.b64decode(sys.argv[1]).decode("utf-8"))
mode = data["mode"]
session_id = data["session_id"]
db_path = data["db_path"]
logs_db_path = data["logs_db_path"]
index_path = data["index_path"]
file_path = data.get("file_path")

def parse_iso(value):
    if not value:
        return None
    text = str(value)
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        return dt.datetime.fromisoformat(text)
    except Exception:
        return None

def to_epoch_seconds(value):
    parsed = parse_iso(value)
    if not parsed:
        return 0
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=dt.timezone.utc)
    return int(parsed.timestamp())

def to_epoch_millis(value):
    parsed = parse_iso(value)
    if not parsed:
        return 0
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=dt.timezone.utc)
    return int(parsed.timestamp() * 1000)

def normalize_db_cwd(cwd):
    if not cwd:
        return cwd
    if cwd.startswith("\\\\?\\"):
        return cwd
    if re.match(r"^[A-Za-z]:\\", cwd):
        return "\\\\?\\" + cwd
    return cwd

def title_from_path(path):
    name = os.path.splitext(os.path.basename(path or ""))[0]
    return name or session_id

def load_session_payload(path):
    meta = None
    title = ""
    first_user_message = ""
    response_user_message = ""
    approval_mode = None
    sandbox_policy = None
    model = None
    reasoning_effort = None
    created_at_iso = None
    updated_at_iso = None
    tokens_used = 0

    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            raw = raw.strip()
            if not raw:
                continue
            try:
                item = json.loads(raw)
            except Exception:
                continue

            line_timestamp = item.get("timestamp")
            if line_timestamp:
                if created_at_iso is None:
                    created_at_iso = line_timestamp
                updated_at_iso = line_timestamp

            item_type = item.get("type")
            payload = item.get("payload") or {}

            if item_type == "session_meta" and meta is None:
                meta = payload
                created_at_iso = meta.get("timestamp") or created_at_iso
                updated_at_iso = meta.get("timestamp") or updated_at_iso
                continue

            if item_type == "turn_context":
                approval_mode = payload.get("approval_policy") or approval_mode
                if payload.get("sandbox_policy") is not None:
                    sandbox_policy = json.dumps(payload.get("sandbox_policy"), ensure_ascii=False, separators=(",", ":"))
                model = payload.get("model") or model
                reasoning_effort = payload.get("effort") or payload.get("reasoning_effort") or reasoning_effort
                continue

            if item_type == "event_msg":
                event_type = payload.get("type")
                if event_type == "thread_name_updated" and payload.get("thread_name"):
                    title = str(payload.get("thread_name")).strip()
                elif event_type == "user_message" and not first_user_message and payload.get("message"):
                    first_user_message = str(payload.get("message")).strip()
                elif event_type == "token_count":
                    info = payload.get("info") or {}
                    total = info.get("total_token_usage") or {}
                    if isinstance(total, dict):
                        tokens_used = int(total.get("total_tokens") or tokens_used or 0)

            if item_type == "response_item":
                response_payload = payload
                if response_payload.get("type") == "message" and response_payload.get("role") == "user" and not response_user_message:
                    content = response_payload.get("content")
                    if isinstance(content, dict):
                        text = content.get("text")
                    elif isinstance(content, list):
                        text = ""
                        for part in content:
                            if isinstance(part, dict) and part.get("text"):
                                text = part.get("text")
                                break
                    else:
                        text = None
                    if text:
                        response_user_message = str(text).strip()

    if not meta:
        raise RuntimeError("未找到 session_meta。")

    sid = str(meta.get("id") or session_id)
    cwd = str(meta.get("cwd") or "")
    title = title or first_user_message or title_from_path(path)
    source = str(meta.get("source") or "vscode")
    model_provider = str(meta.get("model_provider") or "openai")
    cli_version = str(meta.get("cli_version") or "")
    approval_mode = approval_mode or "never"
    sandbox_policy = sandbox_policy or "{\"type\":\"danger-full-access\"}"
    model = model or "gpt-5.4"
    reasoning_effort = reasoning_effort or "medium"
    first_user_message = first_user_message or response_user_message or title
    created_at_iso = meta.get("timestamp") or created_at_iso or updated_at_iso
    updated_at_iso = updated_at_iso or created_at_iso

    return {
        "SessionId": sid,
        "RolloutPath": os.path.abspath(path),
        "CreatedAt": to_epoch_seconds(created_at_iso),
        "UpdatedAt": to_epoch_seconds(updated_at_iso),
        "CreatedAtMs": to_epoch_millis(created_at_iso),
        "UpdatedAtMs": to_epoch_millis(updated_at_iso),
        "Source": source,
        "ModelProvider": model_provider,
        "Cwd": normalize_db_cwd(cwd),
        "Title": title.strip(),
        "SandboxPolicy": sandbox_policy,
        "ApprovalMode": approval_mode,
        "CliVersion": cli_version,
        "FirstUserMessage": first_user_message.strip(),
        "Model": model,
        "ReasoningEffort": reasoning_effort,
        "UpdatedAtIso": updated_at_iso or dt.datetime.now(dt.timezone.utc).isoformat().replace("+00:00", "Z"),
        "TokensUsed": tokens_used,
    }

def sync_index_file(index_path, mode, sid, payload=None):
    rows = []
    if os.path.exists(index_path):
        with open(index_path, "r", encoding="utf-8") as f:
            for raw in f:
                raw = raw.strip()
                if not raw:
                    continue
                try:
                    row = json.loads(raw)
                except Exception:
                    continue
                if row.get("id") != sid:
                    rows.append(row)

    if mode == "upsert" and payload:
        rows.append({
            "id": payload["SessionId"],
            "thread_name": payload["Title"],
            "updated_at": payload["UpdatedAtIso"],
        })

    rows.sort(key=lambda item: str(item.get("updated_at") or ""))
    directory = os.path.dirname(index_path)
    if directory and not os.path.isdir(directory):
        os.makedirs(directory, exist_ok=True)
    with open(index_path, "w", encoding="utf-8", newline="") as f:
        for row in rows:
            f.write(json.dumps(row, ensure_ascii=False, separators=(",", ":")))
            f.write("\n")

payload = None
if mode == "upsert":
    if not file_path or not os.path.exists(file_path):
        raise RuntimeError("session 文件不存在，无法同步索引。")
    payload = load_session_payload(file_path)
    session_id = payload["SessionId"]

sync_index_file(index_path, mode, session_id, payload)

if os.path.exists(db_path):
    con = sqlite3.connect(db_path)
    cur = con.cursor()

    if mode == "delete":
        cur.execute("DELETE FROM threads WHERE id = ?", (session_id,))
    else:
        p = payload
        cur.execute("SELECT tokens_used FROM threads WHERE id = ?", (p["SessionId"],))
        existing = cur.fetchone()
        tokens_used = p["TokensUsed"]
        if not tokens_used and existing:
            tokens_used = existing[0] or 0

        cur.execute("SELECT 1 FROM threads WHERE id = ?", (p["SessionId"],))
        exists = cur.fetchone() is not None
        values = (
            p["RolloutPath"],
            p["CreatedAt"],
            p["UpdatedAt"],
            p["Source"],
            p["ModelProvider"],
            p["Cwd"],
            p["Title"],
            p["SandboxPolicy"],
            p["ApprovalMode"],
            tokens_used,
            1 if p["FirstUserMessage"] else 0,
            0,
            p["CliVersion"],
            p["FirstUserMessage"],
            None,
            None,
            "enabled",
            p["Model"],
            p["ReasoningEffort"],
            None,
            p["CreatedAtMs"],
            p["UpdatedAtMs"],
            p["SessionId"],
        )
        if exists:
            cur.execute(
                """
                UPDATE threads
                SET rollout_path = ?, created_at = ?, updated_at = ?, source = ?, model_provider = ?,
                    cwd = ?, title = ?, sandbox_policy = ?, approval_mode = ?, tokens_used = ?,
                    has_user_event = ?, archived = ?, cli_version = ?, first_user_message = ?,
                    agent_nickname = ?, agent_role = ?, memory_mode = ?, model = ?,
                    reasoning_effort = ?, agent_path = ?, created_at_ms = ?, updated_at_ms = ?
                WHERE id = ?
                """,
                values,
            )
        else:
            cur.execute(
                """
                INSERT INTO threads (
                    rollout_path, created_at, updated_at, source, model_provider, cwd, title,
                    sandbox_policy, approval_mode, tokens_used, has_user_event, archived, cli_version,
                    first_user_message, agent_nickname, agent_role, memory_mode, model,
                    reasoning_effort, agent_path, created_at_ms, updated_at_ms, id
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                values,
            )

    con.commit()
    con.close()

def replace_logs_cwd(logs_db_path, sid, old_cwd, new_cwd):
    if not os.path.exists(logs_db_path) or not old_cwd or not new_cwd or old_cwd == new_cwd:
        return

    old_variants = [
        old_cwd,
        old_cwd.replace("\\", "\\\\"),
        old_cwd.replace("\\", "\\\\\\\\"),
        normalize_db_cwd(old_cwd),
        normalize_db_cwd(old_cwd).replace("\\", "\\\\"),
        normalize_db_cwd(old_cwd).replace("\\", "\\\\\\\\"),
    ]
    new_variants = [
        new_cwd,
        new_cwd.replace("\\", "\\\\"),
        new_cwd.replace("\\", "\\\\\\\\"),
        normalize_db_cwd(new_cwd),
        normalize_db_cwd(new_cwd).replace("\\", "\\\\"),
        normalize_db_cwd(new_cwd).replace("\\", "\\\\\\\\"),
    ]

    con = sqlite3.connect(logs_db_path)
    cur = con.cursor()
    cur.execute("SELECT id, feedback_log_body FROM logs WHERE thread_id = ? AND feedback_log_body IS NOT NULL", (sid,))
    rows = cur.fetchall()
    for row_id, body in rows:
        updated = body
        for old, new in zip(old_variants, new_variants):
            updated = updated.replace(old, new)
        if updated != body:
            cur.execute("UPDATE logs SET feedback_log_body = ? WHERE id = ?", (updated, row_id))
    con.commit()
    con.close()

if mode == "upsert" and payload:
    old_cwd = None
    try:
        with open(file_path, "r", encoding="utf-8") as f:
            for raw in f:
                raw = raw.strip()
                if not raw:
                    continue
                item = json.loads(raw)
                if item.get("type") == "session_meta":
                    old_cwd = None
                    break
    except Exception:
        old_cwd = None

    # Logs are append-only telemetry. They still contain the old cwd after moving a thread,
    # and the desktop UI can use them while rebuilding local views.
    candidates = []
    if os.path.exists(logs_db_path):
        con = sqlite3.connect(logs_db_path)
        cur = con.cursor()
        cur.execute("SELECT feedback_log_body FROM logs WHERE thread_id = ? AND feedback_log_body LIKE '%cwd:%' LIMIT 20", (session_id,))
        for (body,) in cur.fetchall():
            match = re.search(r'cwd: Some\("([^"]+)"\)', body or "")
            if match:
                try:
                    candidates.append(bytes(match.group(1), "utf-8").decode("unicode_escape"))
                except Exception:
                    candidates.append(match.group(1).replace("\\\\", "\\"))
        con.close()
    new_cwd_for_logs = payload["Cwd"]
    if new_cwd_for_logs.startswith("\\\\?\\"):
        new_cwd_for_logs = new_cwd_for_logs[4:]
    for candidate in candidates:
        replace_logs_cwd(logs_db_path, session_id, candidate, new_cwd_for_logs)
'@

    $tempPyPath = Join-Path $env:TEMP ('codex-session-sync-' + [guid]::NewGuid().ToString() + '.py')
    try {
        [System.IO.File]::WriteAllText($tempPyPath, $pythonScript, (New-Object System.Text.UTF8Encoding($false)))
        $output = & $python.File @($python.Args + @($tempPyPath, $encoded)) 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw ("同步 CodeX SQLite 索引失败。模式：{0}，Session：{1}，文件：{2}，详情：{3}" -f $Mode, $SessionId, $FilePath, (($output | Out-String).Trim()))
        }
    }
    catch {
        throw ("同步 CodeX 本地索引时发生异常：{0}" -f $_.Exception.Message)
    }
    finally {
        if (Test-Path -LiteralPath $tempPyPath) {
            Remove-Item -LiteralPath $tempPyPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Assert-CodexIndexSynced {
    param(
        [Parameter(Mandatory)]
        [string]$SessionId,
        [Parameter(Mandatory)]
        [string]$ExpectedCwd
    )

    $python = Get-PythonLauncher
    if ($null -eq $python) {
        throw '未找到可用的 Python，无法校验 CodeX 本地索引。'
    }

    $stateDbPath = Join-Path $env:USERPROFILE '.codex\state_5.sqlite'
    if (-not (Test-Path -LiteralPath $stateDbPath -PathType Leaf)) {
        throw '未找到 CodeX SQLite 索引文件，无法确认重启后是否可见。'
    }

    $expectedDbCwd = Normalize-CodexDbCwd -Cwd $ExpectedCwd
    $verifyRequest = [PSCustomObject]@{
        db_path      = $stateDbPath
        session_id   = $SessionId
        expected_cwd = $expectedDbCwd
    }

    $json = ConvertTo-JsonCompat -Value $verifyRequest -Depth 20 -Compress
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
    $pythonScript = @'
import base64
import json
import sqlite3
import sys

data = json.loads(base64.b64decode(sys.argv[1]).decode("utf-8"))
con = sqlite3.connect(data["db_path"])
con.row_factory = sqlite3.Row
cur = con.cursor()
cur.execute("""
SELECT id, cwd, title, first_user_message, model, reasoning_effort, archived
FROM threads
WHERE id = ?
""", (data["session_id"],))
row = cur.fetchone()
con.close()

if row is None:
    raise SystemExit("SQLite 索引中未找到该线程。")
if row["cwd"] != data["expected_cwd"]:
    raise SystemExit("SQLite 索引 cwd 不匹配：" + repr(row["cwd"]))
if row["archived"] != 0:
    raise SystemExit("SQLite 索引 archived 不是 0。")
for key in ("title", "first_user_message", "model", "reasoning_effort"):
    if row[key] is None or str(row[key]).strip() == "":
        raise SystemExit("SQLite 索引字段为空：" + key)
print(json.dumps({
    "title": row["title"],
    "first_user_message": row["first_user_message"],
    "model": row["model"],
    "reasoning_effort": row["reasoning_effort"],
}, ensure_ascii=True, separators=(",", ":")))
'@

    $tempPyPath = Join-Path $env:TEMP ('codex-session-verify-' + [guid]::NewGuid().ToString() + '.py')
    try {
        [System.IO.File]::WriteAllText($tempPyPath, $pythonScript, (New-Object System.Text.UTF8Encoding($false)))
        $output = & $python.File @($python.Args + @($tempPyPath, $encoded)) 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw ("CodeX 本地索引校验失败：{0}" -f (($output | Out-String).Trim()))
        }
    }
    catch {
        throw ("校验 CodeX 本地索引时发生异常。Session：{0}，期望项目：{1}，详情：{2}" -f $SessionId, $ExpectedCwd, $_.Exception.Message)
    }
    finally {
        if (Test-Path -LiteralPath $tempPyPath) {
            Remove-Item -LiteralPath $tempPyPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Confirm-CodexIndexStable {
    param(
        [Parameter(Mandatory)]
        [string]$SessionId,
        [Parameter(Mandatory)]
        [string]$ExpectedCwd
    )

    Assert-CodexIndexSynced -SessionId $SessionId -ExpectedCwd $ExpectedCwd
    Start-Sleep -Milliseconds 1500
    Assert-CodexIndexSynced -SessionId $SessionId -ExpectedCwd $ExpectedCwd
}

function Remove-SessionFile {
    param(
        [Parameter(Mandatory)]
        [object]$Session
    )

    if (-not (Ensure-CodexClosedForWrite -ActionName '删除')) {
        return
    }
    Assert-NoCodexProcessForWrite -ActionName '删除'

    Show-Header '删除线程'
    Write-Host "标题：$($Session.DisplayTitle)"
    Write-Host "文件：$($Session.FilePath)"
    Write-Host ''
    $confirm = (Read-Host '确认删除吗？输入 Y 确认').Trim()
    if ($confirm -notmatch '^(Y|y)$') {
        Write-Host '已取消删除。' -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    try {
        if (-not (Test-Path -LiteralPath $Session.FilePath -PathType Leaf -ErrorAction Stop)) {
            throw ("待删除文件不存在：{0}" -f $Session.FilePath)
        }
        Remove-Item -LiteralPath $Session.FilePath -Force -ErrorAction Stop
        Invoke-CodexIndexSync -Mode delete -SessionId $Session.SessionId
    }
    catch {
        Show-Header '删除失败'
        Write-Host '删除线程时发生异常，文件或索引可能未完成更新。' -ForegroundColor Red
        Write-Host ("文件：{0}" -f $Session.FilePath)
        Write-Host ("Session ID：{0}" -f $Session.SessionId)
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    Write-Host '删除完成。' -ForegroundColor Green
    Pause-IfNeeded -Prompt '按任意键返回项目列表'
    return [PSCustomObject]@{
        Action = 'delete'
    }
}

function Copy-SessionFile {
    param(
        [Parameter(Mandatory)]
        [object]$Session,
        [Parameter(Mandatory)]
        [object[]]$Projects
    )

    $targetProject = Select-Project -Projects $Projects -Title '选择复制目标项目' -AllowBack
    if ($null -eq $targetProject) {
        return
    }

    Show-Header '复制确认'
    Write-Host "源项目：$($Session.Cwd)"
    Write-Host "目标项目：$($targetProject.Cwd)"
    Write-Host "线程：$($Session.DisplayTitle)"
    Write-Host ''
    $confirmCopy = Read-Host '确认执行复制吗？输入 Y 确认'
    if ([string]::IsNullOrWhiteSpace($confirmCopy) -or $confirmCopy.Trim() -notmatch '^(Y|y)$') {
        Write-Host '已取消复制。' -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    if (-not (Ensure-CodexClosedForWrite -ActionName '复制')) {
        return
    }
    Assert-NoCodexProcessForWrite -ActionName '复制'

    $newId = New-UniqueSessionId
    $now = Get-Date
    $targetDirectory = Join-Path $script:SessionsRoot ($now.ToString('yyyy\\MM\\dd'))
    $targetFileName = 'rollout-{0}-{1}.jsonl' -f $now.ToString('yyyy-MM-ddTHH-mm-ss'), $newId
    $targetPath = Join-Path $targetDirectory $targetFileName

    try {
        $content = Convert-SessionForCopy -SourcePath $Session.FilePath -SourceCwd $Session.Cwd -TargetCwd $targetProject.Cwd -OldSessionId $Session.SessionId -NewSessionId $newId
        if ($content.Count -eq 0) {
            throw '源 session 文件内容为空，已取消复制。'
        }
        Write-Utf8FileSafely -Path $targetPath -Lines $content
        $verifiedInfo = Get-VerifiedSessionPlacement -FilePath $targetPath -ExpectedCwd $targetProject.Cwd
        if ($null -eq $verifiedInfo) {
            throw '新 session 文件写入后无法解析，请检查文件内容是否完整。'
        }
        Assert-NoCodexProcessForWrite -ActionName '复制'
        Invoke-CodexIndexSync -Mode upsert -SessionId $newId -FilePath $targetPath
        Confirm-CodexIndexStable -SessionId $newId -ExpectedCwd $targetProject.Cwd
    }
    catch {
        Show-Header '复制失败'
        Write-Host '复制线程时发生异常，已尽量保留原始文件不变。' -ForegroundColor Red
        Write-Host ("源文件：{0}" -f $Session.FilePath)
        Write-Host ("目标文件：{0}" -f $targetPath)
        Write-Host ("新 Session ID：{0}" -f $newId)
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    Show-Header '复制完成'
    Write-Host "源项目：$($Session.Cwd)"
    Write-Host "目标项目：$($targetProject.Cwd)"
    Write-Host "新文件：$targetPath"
    Write-Host "新 Session ID：$newId"
    Write-Host "校验标题：$($verifiedInfo.DisplayTitle)"
    Write-Host "校验时间：$($verifiedInfo.TimestampText)"
    Pause-IfNeeded -Prompt '按任意键返回项目列表'
    return [PSCustomObject]@{
        Action    = 'copy'
        TargetCwd = $targetProject.Cwd
        FilePath  = $targetPath
    }
}

function Move-SessionProject {
    param(
        [Parameter(Mandatory)]
        [object]$Session,
        [Parameter(Mandatory)]
        [object[]]$Projects
    )

    $targetProject = Select-Project -Projects $Projects -Title '选择移动目标项目' -AllowBack
    if ($null -eq $targetProject) {
        return
    }

    if ($targetProject.Cwd -eq $Session.Cwd) {
        Show-Header '移动线程'
        Write-Host '目标项目与当前项目相同，无需移动。' -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    Show-Header '移动确认'
    Write-Host "原项目：$($Session.Cwd)"
    Write-Host "目标项目：$($targetProject.Cwd)"
    Write-Host "线程：$($Session.DisplayTitle)"
    Write-Host ''
    $confirmMove = Read-Host '确认执行移动吗？输入 Y 确认'
    if ([string]::IsNullOrWhiteSpace($confirmMove) -or $confirmMove.Trim() -notmatch '^(Y|y)$') {
        Write-Host '已取消移动。' -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    if (-not (Ensure-CodexClosedForWrite -ActionName '移动')) {
        return
    }
    Assert-NoCodexProcessForWrite -ActionName '移动'

    try {
        $content = Convert-SessionCwdOnly -SourcePath $Session.FilePath -SourceCwd $Session.Cwd -TargetCwd $targetProject.Cwd
        if ($content.Count -eq 0) {
            throw '源 session 文件内容为空，已取消移动。'
        }
        Write-Utf8FileSafely -Path $Session.FilePath -Lines $content
        $verifiedInfo = Get-VerifiedSessionPlacement -FilePath $Session.FilePath -ExpectedCwd $targetProject.Cwd
        if ($null -eq $verifiedInfo) {
            throw 'session 文件写入后无法解析，请检查文件内容是否完整。'
        }
        Assert-NoCodexProcessForWrite -ActionName '移动'
        Invoke-CodexIndexSync -Mode upsert -SessionId $Session.SessionId -FilePath $Session.FilePath
        Confirm-CodexIndexStable -SessionId $Session.SessionId -ExpectedCwd $targetProject.Cwd
    }
    catch {
        Show-Header '移动失败'
        Write-Host '移动线程时发生异常。若文件已写入失败，脚本会优先尝试恢复 .bak 备份。' -ForegroundColor Red
        Write-Host ("文件：{0}" -f $Session.FilePath)
        Write-Host ("原项目：{0}" -f $Session.Cwd)
        Write-Host ("目标项目：{0}" -f $targetProject.Cwd)
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        Pause-IfNeeded -Prompt '按任意键返回线程操作'
        return
    }

    Show-Header '移动完成'
    Write-Host "原项目：$($Session.Cwd)"
    Write-Host "目标项目：$($targetProject.Cwd)"
    Write-Host "文件：$($Session.FilePath)"
    Write-Host "校验标题：$($verifiedInfo.DisplayTitle)"
    Write-Host "校验时间：$($verifiedInfo.TimestampText)"
    Pause-IfNeeded -Prompt '按任意键返回项目列表'
    return [PSCustomObject]@{
        Action    = 'move'
        TargetCwd = $targetProject.Cwd
        FilePath  = $Session.FilePath
    }
}

function Show-SessionActions {
    param(
        [Parameter(Mandatory)]
        [object]$Session,
        [Parameter(Mandatory)]
        [object[]]$Projects
    )

    while ($true) {
        Show-Header '线程操作'
        Write-Host "标题：$($Session.DisplayTitle)"
        Write-Host "时间：$($Session.TimestampText)"
        Write-Host "项目：$($Session.Cwd)"
        Write-Host "文件：$($Session.FilePath)"
        Write-Host ''
        Write-Host ' 1. 删除'
        Write-Host ' 2. 复制到其他项目'
        Write-Host ' 3. 移动到其他项目'
        Write-Host ' 0. 返回线程列表'
        $action = Read-MenuNumber -Prompt '请选择操作' -Min 1 -Max 3 -AllowZero

        switch ($action) {
            0 { return }
            1 {
                return (Remove-SessionFile -Session $Session)
            }
            2 {
                return (Copy-SessionFile -Session $Session -Projects $Projects)
            }
            3 {
                return (Move-SessionProject -Session $Session -Projects $Projects)
            }
        }
    }
}

function Start-Manager {
    $preferredProjectCwd = $null

    while ($true) {
        if (-not (Ensure-SessionsRootExists)) {
            Pause-IfNeeded -Prompt '按任意键重试，或直接关闭窗口退出'
            continue
        }

        $sessions = @(Get-AllSessions)
        if ($sessions.Count -eq 0) {
            Show-Header 'Codex Session 管理工具'
            Write-Host '未解析到任何可用的 session 文件。' -ForegroundColor Yellow
            Show-SessionReadDiagnostics
            Pause-IfNeeded -Prompt '按任意键刷新，或直接关闭窗口退出'
            continue
        }

        $projects = @(Get-Projects -Sessions $sessions)

        if ($projects.Count -eq 0) {
            Show-Header 'Codex Session 管理工具'
            Write-Host '未解析到任何可用的 session 文件。' -ForegroundColor Yellow
            Show-SessionReadDiagnostics
            Pause-IfNeeded -Prompt '按任意键刷新，或直接关闭窗口退出'
            continue
        }

        $project = $null
        if ($preferredProjectCwd) {
            $project = $projects | Where-Object Cwd -eq $preferredProjectCwd | Select-Object -First 1
            $preferredProjectCwd = $null
        }

        if ($null -eq $project) {
            $project = Select-Project -Projects $projects -Title '项目列表' -AllowBack
        }

        if ($null -eq $project) {
            Show-Header 'Codex Session 管理工具'
            Write-Host '程序已退出。'
            return 0
        }

        $session = Select-Session -Sessions $sessions -Project $project
        if ($null -eq $session) {
            continue
        }

        $actionResult = Show-SessionActions -Session $session -Projects $projects
        if ($null -ne $actionResult -and ($actionResult.Action -eq 'move' -or $actionResult.Action -eq 'copy')) {
            $preferredProjectCwd = [string]$actionResult.TargetCwd
        }
    }
}

try {
    exit (Start-Manager)
}
catch {
    Show-Header 'Codex Session 管理工具'
    Write-Host '程序运行时发生异常。' -ForegroundColor Red
    Write-Host ''
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    if ($_.InvocationInfo -and $_.InvocationInfo.ScriptLineNumber) {
        Write-Host ("出错位置：第 {0} 行" -f $_.InvocationInfo.ScriptLineNumber) -ForegroundColor Yellow
    }
    if ($_.InvocationInfo -and $_.InvocationInfo.Line) {
        Write-Host ("出错语句：{0}" -f $_.InvocationInfo.Line.Trim()) -ForegroundColor DarkYellow
    }
    Pause-IfNeeded -Prompt '按任意键关闭窗口'
    exit 1
}
