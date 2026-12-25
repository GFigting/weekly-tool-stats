param(
    # 回填起点（仅首次运行或 -FullBackfill 时使用）；平时增量窗口从检查点开始。
    [string]$BackfillSinceUtc = '2026-11-01T00:00:00Z',
    # 首次接入或需要历史补齐时打开：忽略 RSS 时代的旧检查点，从 BackfillSinceUtc 全量拉取。
    [switch]$FullBackfill,
    [switch]$DeferCheckpoint
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
New-Item -ItemType Directory -Force -Path $data | Out-Null

$logPath = Join-Path $data 'run-log.json'
$itemsPath = Join-Path $data 'items.json'
$log = $null
if (Test-Path -LiteralPath $logPath) {
    $log = Get-Content -Raw -Encoding utf8 $logPath | ConvertFrom-Json -DateKind String
}

# Capture a fixed upper boundary before the network request. Issue creation
# timestamps after this instant are picked up in the next synchronization.
$syncTo = [datetimeoffset]::UtcNow
$syncStarted = $syncTo

# ── 增量窗口按 created_at 计数；请求下界回退一天，最终严格筛选窗口。
$checkpoint = $null
$usedBackfill = $false
if ($log) {
    if ($log.lastSyncAtUtc) { $checkpoint = [datetimeoffset]::Parse([string]$log.lastSyncAtUtc, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime() }
    elseif ($log.lastFetchedUtc) { $checkpoint = [datetimeoffset]::Parse([string]$log.lastFetchedUtc, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime() }
    if ($log.coverageGap -and $log.sourceMode -ne 'github-api' -and $log.windowFromUtc) {
        $checkpoint = [datetimeoffset]::Parse([string]$log.windowFromUtc, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
        $usedBackfill = $true
    }
}
if (-not $checkpoint -or $FullBackfill) {
    $checkpoint = [datetimeoffset]::Parse($BackfillSinceUtc, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
    $usedBackfill = $true
}
if ($checkpoint -gt $syncTo) {
    throw "同步检查点晚于当前时间：$($checkpoint.ToString('o'))"
}
$sinceIso = $checkpoint.AddDays(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")

# ── 认证检查：无认证 gh api 配额极低，直接失败保留旧检查点。
gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
    throw 'gh CLI 认证不可用；保留原检查点，不推进数据窗口。'
}

function Invoke-GhIssuesPage {
    param([int]$Page, [string]$Since)
    # state=all 覆盖已关闭 Issue；since 按 updated_at 过滤，结果再按 created_at 筛选。
    $raw = @(gh api "repos/ruanyf/weekly/issues?per_page=100&page=$Page&state=all&sort=created&direction=asc&since=$Since" 2>&1)
    $code = $LASTEXITCODE
    $json = ($raw | ForEach-Object { "$_" }) -join "`n"
    if ($code -ne 0) { throw "gh api Issue 分页失败（page=$Page）：$json" }
    return @($json | ConvertFrom-Json)
}

$pages = New-Object System.Collections.Generic.List[object]
$pageIndex = 1
$rateLimited = $false
try {
    while ($true) {
        $pageRows = Invoke-GhIssuesPage -Page $pageIndex -Since $sinceIso
        if ($pageRows.Count -eq 0) { break }
        $pages.AddRange([object[]]$pageRows)
        if ($pageRows.Count -lt 100) { break }
        $pageIndex++
        Start-Sleep -Milliseconds 150
    }
} catch {
    $rateLimited = "$_" -match '403|429|rate.?limit'
    throw "Issue 拉取中断，保留原检查点：$_"
}

# ── 每个 Issue 编号仅保留一条记录，API 本体覆盖旧 RSS 数据。
$allRows = [ordered]@{}
if (Test-Path -LiteralPath $itemsPath) {
    foreach ($old in (Get-Content -Raw -Encoding utf8 $itemsPath | ConvertFrom-Json)) {
        if (-not $old.issue) { continue }
        $allRows[[string]$old.issue] = $old
    }
}

$rows = New-Object System.Collections.Generic.List[object]
$trimChars = @(')',']','>', '.',',',';', '。','，','、','；','：','？','！','（','）','【','】','《','》','·','…')
foreach ($c in $pages) {
    # 排除 Pull Request：issues 列表端点会混入 PR，投稿统计只要 Issue。
    if ($c.pull_request) {
        $allRows.Remove([string]$c.number)
        continue
    }
    $created = [datetimeoffset]::Parse([string]$c.created_at, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
    $issue = "$($c.number)"
    $author = if ($c.user -and $c.user.login) { [string]$c.user.login } else { '?' }
    $body = [string]$c.body

    # Markdown 正文里的链接与裸 URL 全部提取，供报告拆分为源项目外链。
    $links = New-Object System.Collections.Generic.List[string]
    foreach ($m in [regex]::Matches($body, '(?<![\w.])https?://[^\s<>"\)\]\|]+')) {
        $u = $m.Value
        $na = [regex]::Match($u, '[^\x00-\x7F]')
        if ($na.Success) { $u = $u.Substring(0, $na.Index) }
        $u = $u.TrimEnd([char[]]$trimChars)
        if ($u) { $links.Add($u) }
    }
    $local = $created.ToOffset([TimeSpan]::FromHours(8))
    $record = [pscustomobject]@{
        cid    = "$($c.id)"
        issue  = $issue
        author = $author
        date   = $local.ToString('yyyy-MM-dd')
        time   = $local.ToString('yyyy-MM-dd HH:mm')
        utc    = $created.ToString('o')
        links  = (($links | Select-Object -Unique) -join ' ;; ')
        text   = $body
        title  = [string]$c.title
        body   = $body
        state  = [string]$c.state
        labels = (($c.labels | ForEach-Object { $_.name }) -join ',')
        created = $created.ToString('o')
        comments = [int]$c.comments
        source = 'api'
    }
    $allRows[$issue] = $record
    if ($created -gt $checkpoint -and $created -le $syncTo) { $rows.Add($record) }
}

# Write snapshot first, then atomically replace the checkpoint. If snapshot
# writing fails, the old checkpoint remains and the same window is retried.
$orderedRows = @($allRows.Values | Sort-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) })
$itemsTemp = "$itemsPath.tmp"
ConvertTo-Json -InputObject $orderedRows -Depth 4 | Set-Content -Path $itemsTemp -Encoding utf8
Move-Item -LiteralPath $itemsTemp -Destination $itemsPath -Force

# GitHub API is authoritative for this snapshot. Legacy RSS coverage can be
# repaired by -FullBackfill; the legacy run-log signal is retained as metadata.
$coverageGap = [bool]($log -and $log.coverageGap -and $log.sourceMode -ne 'github-api' -and -not $FullBackfill)

$completed = [datetimeoffset]::UtcNow
$newLog = [ordered]@{
    lastSyncAtUtc       = $(if ($DeferCheckpoint) { $checkpoint.ToString('o') } else { $syncTo.ToString('o') })
    lastFetchedUtc      = $(if ($DeferCheckpoint) { $checkpoint.ToString('o') } else { $syncTo.ToString('o') })
    checkpointHeld      = [bool]$DeferCheckpoint
    lastRunStartedUtc   = $syncStarted.ToString('o')
    lastRunCompletedUtc = $completed.ToString('o')
    windowFromUtc       = $checkpoint.ToString('o')
    windowToUtc         = $syncTo.ToString('o')
    fetchedCount        = $rows.Count
    issueCount          = $rows.Count
    totalIssues         = $orderedRows.Count
    requestSinceUtc     = $sinceIso
    issueCommentCount   = $rows.Count
    nonIssueCount       = 0
    totalComments       = $orderedRows.Count
    feedItemCount       = $pages.Count
    feedOldestUtc       = $(if ($pages.Count) { ([datetimeoffset]::Parse([string]$pages[0].created_at)).ToUniversalTime().ToString('o') } else { '' })
    feedNewestUtc       = $(if ($pages.Count) { ([datetimeoffset]::Parse([string]$pages[$pages.Count - 1].created_at)).ToUniversalTime().ToString('o') } else { '' })
    coverageGap         = $coverageGap
    sourceMode          = 'github-api'
    backfill            = [bool]$usedBackfill
}
$logTemp = "$logPath.tmp"
$newLog | ConvertTo-Json | Set-Content -Path $logTemp -Encoding utf8
Move-Item -LiteralPath $logTemp -Destination $logPath -Force

$zone = [TimeSpan]::FromHours(8)
$fromLocal = $checkpoint.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$toLocal = $syncTo.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$modeText = if ($usedBackfill) { '回填' } else { '增量' }
Write-Output ("SYNC_FROM={0} SYNC_TO={1} FETCHED={2} TOTAL={3} API_ITEMS={4} PAGES={5} CHECKPOINT={6} HELD={7} MODE={8} COVERAGE_GAP=False" -f $fromLocal, $toLocal, $rows.Count, $orderedRows.Count, $pages.Count, $pageIndex, $newLog.lastSyncAtUtc, [bool]$DeferCheckpoint, $modeText)
