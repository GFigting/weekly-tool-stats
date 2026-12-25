$ErrorActionPreference = 'stop'
$root = Split-Path -Parent $PSScriptRoot

# ① 捕获同步上界，分页抓取 Issue 投稿帖；不请求 Issue comments 列表。
& (Join-Path $PSScriptRoot 'fetch.ps1') -DeferCheckpoint

# ② 刷新 GitHub Issue 元数据（有缓存则直接使用，遇到 403 rate‑limit 则跳过重试，保留上次快照）
& (Join-Path $PSScriptRoot 'issues.ps1')

# 只有认证元数据刷新成功，才提交本轮数据检查点；失败时保留重试窗口。
$refresh = Get-Content -Raw (Join-Path $root 'data/refresh-status.json') | ConvertFrom-Json
$logPath = Join-Path $root 'data/run-log.json'
$sync = Get-Content -Raw $logPath | ConvertFrom-Json -DateKind String
if ($refresh.success -and -not $sync.coverageGap) {
    $sync.lastSyncAtUtc = $sync.windowToUtc
    $sync.lastFetchedUtc = $sync.windowToUtc
    $sync.checkpointHeld = $false
} else {
    Write-Warning 'Issue 刷新未完成，保留旧缓存与数据检查点。'
}
$sync.lastRunCompletedUtc = [datetimeoffset]::UtcNow.ToString('o')
$sync | ConvertTo-Json | Set-Content "$logPath.tmp" -Encoding utf8
Move-Item -LiteralPath "$logPath.tmp" -Destination $logPath -Force

# ③ 生成年度 HTML 报告（不再产生 CSV）
& (Join-Path $PSScriptRoot 'gen-report.ps1')

# ④ 生成带当日日期的本周动态报告（HTML）
& (Join-Path $PSScriptRoot 'period-report.ps1')

# ⑤ 生成 GitHub Pages 静态站点（index + weekly 历史周报 + RSS feed）
& (Join-Path $PSScriptRoot 'gen-site.ps1')

Write-Output ("DONE. reports -> {0}" -f (Join-Path $root 'reports'))
