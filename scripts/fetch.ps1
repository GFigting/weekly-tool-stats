$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
New-Item -ItemType Directory -Force -Path $data | Out-Null

# ──①️⃣ 读取上次抓取时间（如果有的话）
$logPath = Join-Path $data 'run-log.json'
$since = ''
if (Test-Path $logPath) {
    $log = Get-Content $logPath -Encoding utf8 | ConvertFrom-Json
    $since = $log.lastFetchedUtc   # ISO8601 字串，例如 "2026-12-10T11:34:41+08:00"
}
# 若没有上次记录（首次运行），就回退 30 天以确保有足够数据
if (-not $since) {
    $since = (Get-Date).AddDays(-30).ToString('o')
}

$feed = 'http://127.0.0.1:1200/github/comments/ruanyf/weekly'
$r = Invoke-WebRequest -Uri $feed -UseBasicParsing -TimeoutSec 40
[xml]$x = $r.Content
$ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
$ns.AddNamespace('dc', 'http://purl.org/dc/elements/1.1/')

# 将 RSS UTC 时间与 checkpoint 统一到带时区的 datetimeoffset。
if ($since) {
    $sinceDto = [datetimeoffset]::Parse([string]$since, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
} else {
    $sinceDto = [datetimeoffset]::MinValue
}

# 合并前次快照，避免 RSSHub 最近 100 条窗口滚动时丢失间隔内旧评论。
$itemsPath = Join-Path $data 'items.json'
$allRows = @{}
if (Test-Path $itemsPath) {
    foreach ($old in (Get-Content -Raw $itemsPath | ConvertFrom-Json)) {
        if ($old.issue -and $old.utc -and $old.author) { $allRows["$($old.issue)|$($old.utc)|$($old.author)"] = $old }
    }
}

$rows = New-Object System.Collections.Generic.List[object]
$i = 0
foreach ($it in $x.rss.channel.item) {
    # RSS 的 pubDate 形如 "Sun, 10 Dec 2026 11:34:41 GMT"
    $dtDto = [datetimeoffset]::Parse($it.pubDate, [System.Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
    $dt = $dtDto.UtcDateTime

    # ──②️⃣ 只保留 since 之后的评论（比较均为 Beijing Time）
    if ($dtDto -lt $sinceDto) { continue }

    $i++
    $desc = [string]$it.description
    $plain = [System.Net.WebUtility]::HtmlDecode($desc)
    $plain = ($plain -replace '<[^>]+>', ' ') -replace '\s+', ' '
    $issue = ''
    if ($it.link -match 'issues/(\d+)') { $issue = $Matches[1] }
    $creatorNode = $it.SelectSingleNode('dc:creator', $ns)
    $author = '?'
    if ($creatorNode) { $author = $creatorNode.InnerText }
    $hrefs = New-Object System.Collections.Generic.List[string]
    foreach ($m in [regex]::Matches($desc, 'href="([^"]+)"')) { $hrefs.Add($m.Groups[1].Value) }
    $record = [pscustomobject]@{
        idx    = $i
        issue  = $issue
        author = $author
        date   = $dt.ToString('yyyy-MM-dd')
        time   = $dt.ToString('yyyy-MM-dd HH:mm')
        utc    = $it.pubDate
        links  = ($hrefs -join ' ;; ')
        text   = $plain
    }
    $rows.Add($record)
    if ($issue) { $allRows["$issue|$($it.pubDate)|$author"] = $record }
}

# ──③️⃣ 写入抓取日志，供次日使用
$now = [datetimeoffset]::Now.ToString('o')
@{
    lastFetchedUtc = $now
    fetchedCount   = $rows.Count
} | ConvertTo-Json | Set-Content -Encoding utf8 $logPath

# 保留历史快照和本次新增；周报再按日期筛选。
@($allRows.Values | Sort-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) }) | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 $itemsPath
Write-Output ("FETCHED={0} (since {1})" -f $rows.Count, $sinceDto.ToString('yyyy-MM-dd HH:mm'))
