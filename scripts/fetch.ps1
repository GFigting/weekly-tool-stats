param(
    [string]$FeedUrl = 'http://127.0.0.1:1200/github/issue/ruanyf/weekly',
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

# Capture a fixed upper boundary before the network request. Items published
# after this instant are deliberately picked up in the next synchronization.
$syncTo = [datetimeoffset]::UtcNow
$syncStarted = $syncTo
$checkpoint = $null
if ($log) {
    if ($log.lastSyncAtUtc) { $checkpoint = [datetimeoffset]::Parse([string]$log.lastSyncAtUtc, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime() }
    elseif ($log.lastFetchedUtc) { $checkpoint = [datetimeoffset]::Parse([string]$log.lastFetchedUtc, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime() }
}
if (-not $checkpoint) {
    # First run / legacy log without checkpoint: seed with 30 days of history.
    $checkpoint = $syncTo.AddDays(-30)
}
if ($checkpoint -gt $syncTo) {
    throw "同步检查点晚于当前时间：$($checkpoint.ToString('o'))"
}

$response = Invoke-WebRequest -Uri $FeedUrl -UseBasicParsing -TimeoutSec 40
[xml]$rss = $response.Content
if (-not $rss.rss.channel.item) {
    throw 'RSS feed 没有可解析的 channel/item 节点；保留原检查点。'
}

$ns = New-Object System.Xml.XmlNamespaceManager($rss.NameTable)
$ns.AddNamespace('dc', 'http://purl.org/dc/elements/1.1/')
$feedItems = @($rss.rss.channel.item)
$feedDates = @($feedItems | ForEach-Object {
    [datetimeoffset]::Parse([string]$_.pubDate, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
} | Sort-Object)
$feedOldest = $feedDates[0]
$feedNewest = $feedDates[-1]

# RSSHub exposes only its newest 100 issues. Mark a coverage gap when the
# source window starts after our checkpoint; still advance after saving what it
# did return, otherwise every daily run would remain stuck at the same checkpoint.
$coverageGap = $checkpoint -lt $feedOldest

# Merge old snapshot first. Replaying the last boundary is safe because the key
# below is deterministic; strict start/end bounds prevent an unbounded reread.
$allRows = @{}
if (Test-Path -LiteralPath $itemsPath) {
    foreach ($old in (Get-Content -Raw -Encoding utf8 $itemsPath | ConvertFrom-Json)) {
        if ($old.issue -and $old.utc -and $old.author) {
            $allRows["$($old.issue)|$($old.utc)|$($old.author)"] = $old
        }
    }
}

$rows = New-Object System.Collections.Generic.List[object]
foreach ($item in $feedItems) {
    $published = [datetimeoffset]::Parse([string]$item.pubDate, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
    $description = [string]$item.description
    $plain = [System.Net.WebUtility]::HtmlDecode($description)
    $plain = ($plain -replace '<[^>]+>', ' ') -replace '\s+', ' '
    $issue = ''
    if ([string]$item.link -match 'issues/(\d+)') { $issue = $Matches[1] }
    $creatorNode = $item.SelectSingleNode('dc:creator', $ns)
    $author = if ($creatorNode) { [string]$creatorNode.InnerText } else { '?' }
    $links = New-Object System.Collections.Generic.List[string]
    foreach ($match in [regex]::Matches($description, 'href="([^"]+)"')) { $links.Add($match.Groups[1].Value) }

    $record = [pscustomobject]@{
        idx    = $rows.Count + 1
        issue  = $issue
        author = $author
        date   = $published.ToOffset([TimeSpan]::FromHours(8)).ToString('yyyy-MM-dd')
        time   = $published.ToOffset([TimeSpan]::FromHours(8)).ToString('yyyy-MM-dd HH:mm')
        utc    = $item.pubDate
        links  = ($links -join ' ;; ')
        text   = $plain
    }
    # Always retain the complete current RSS window, even when a route switch
    # or a fresh checkout makes the incremental checkpoint older than the
    # cached snapshot. Only rows inside (checkpoint, syncTo] count as today's
    # increment.
    if ($issue) { $allRows["$issue|$($item.pubDate)|$author"] = $record }
    if ($published -gt $checkpoint -and $published -le $syncTo) { $rows.Add($record) }
}

# Write snapshot first, then atomically replace the checkpoint. If snapshot
# writing fails, the old checkpoint remains and the same window is retried.
$orderedRows = @($allRows.Values | Sort-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) })
$itemsTemp = "$itemsPath.tmp"
$orderedRows | ConvertTo-Json -Depth 4 | Set-Content -Path $itemsTemp -Encoding utf8
Move-Item -LiteralPath $itemsTemp -Destination $itemsPath -Force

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
    issueCommentCount   = @($rows | Where-Object issue).Count
    nonIssueCount       = @($rows | Where-Object { -not $_.issue }).Count
    totalComments       = $orderedRows.Count
    feedItemCount       = $feedItems.Count
    feedOldestUtc       = $feedOldest.ToString('o')
    feedNewestUtc       = $feedNewest.ToString('o')
    coverageGap         = $coverageGap
}
$logTemp = "$logPath.tmp"
$newLog | ConvertTo-Json | Set-Content -Path $logTemp -Encoding utf8
Move-Item -LiteralPath $logTemp -Destination $logPath -Force

$zone = [TimeSpan]::FromHours(8)
$fromLocal = $checkpoint.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$toLocal = $syncTo.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$gapText = if ($coverageGap) { ' COVERAGE_GAP=True (RSS 100 条窗口未覆盖检查点)' } else { '' }
Write-Output ("SYNC_FROM={0} SYNC_TO={1} FETCHED={2} TOTAL={3} RSS_ITEMS={4} CHECKPOINT={5} HELD={6}{7}" -f $fromLocal, $toLocal, $rows.Count, $orderedRows.Count, $feedItems.Count, $newLog.lastSyncAtUtc, [bool]$DeferCheckpoint, $gapText)
