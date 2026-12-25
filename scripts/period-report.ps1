param([datetimeoffset]$AsOf = [datetimeoffset]::Now)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$root = Split-Path -Parent $PSScriptRoot
$zone = [TimeSpan]::FromHours(8)
$now = $AsOf.ToOffset($zone)
$start = [datetimeoffset]::new($now.Year, $now.Month, $now.Day, 0, 0, 0, $zone).AddDays(-(([int]$now.DayOfWeek + 6) % 7))
$stamp = $now.ToString('yyyy-MM-dd')
$items = @(Get-Content -Raw "$root/data/items.json" | ConvertFrom-Json)
. (Join-Path $PSScriptRoot 'classify.ps1')
. (Join-Path $PSScriptRoot 'exclusions.ps1')
. (Join-Path $PSScriptRoot 'icons.ps1')

# Issue 正文含 Markdown 标记，转纯文本时清理，避免 `**加粗**`、`### 标题` 直接露出。
function Clear-MarkdownNoise([string]$text) {
    if (-not $text) { return '' }
    $t = $text
    $t = [regex]::Replace($t, '!\[[^\]]*\]\([^)]*\)', ' ')
    $t = [regex]::Replace($t, '\[([^\]]*)\]\([^)]*\)', '$1')
    $t = [regex]::Replace($t, '#{1,6}\s+', '')
    $t = [regex]::Replace($t, '\*\*|__|~~|`', '')
    $t = [regex]::Replace($t, '(?:^|\s)[-*]\s+', ' ')
    $t = [regex]::Replace($t, '(?m)^\s*>\s*', '')
    $t = [regex]::Replace($t, '\|', ' ')
    return (($t -replace '\s+', ' ').Trim())
}

. (Join-Path $PSScriptRoot 'post-content.ps1')
$esc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
$catalog = Import-Csv "$root/data/catalog.tsv" -Delimiter "`t"
$metadata = @(Get-Content -Raw "$root/data/issues.json" | ConvertFrom-Json)
$aliases = @{ '14417' = '14416'; '12447' = '12442'; '12710' = '12737'; '13710' = '13728' }
$metaByNumber = @{}
foreach ($m in $metadata) { if ($m.number) { $metaByNumber[[string]$m.number] = $m } }
$catalogByIssue = @{}
foreach ($c in $catalog) { $catalogByIssue[[string]$c.issue] = $true }

# ── 自荐口径：人工目录收录，或 Issue 标题带「自荐」标记且非文章/资料/勘误/招聘。
function Test-SelfIntroIssue {
    param([string]$Number)
    $num = [string]$Number
    if (-not $num) { return $false }
    if (Test-ExcludedIssue $num) { return $false }
    # 人工目录只是分类信号，不替代自荐投稿筛选。
    $m = $metaByNumber[$num]
    if (-not $m -or -not ([string]$m.title).Trim()) { return $false }
    $t = [string]$m.title
    if (Test-NonToolSubmission $t) { return $false }
    if ($t -match '周刊问题|谁在招人|招聘|勘误|错误指正|错别字|404|测试|已关闭') { return $false }
    return (Test-SelfIntroIssueTitle $t)
}

function Get-ToolRows {
    param([object[]]$SourceItems, [datetimeoffset]$At)

    $groups = @($SourceItems | Where-Object { -not (Test-ExcludedIssue ([string]$_.issue)) } | Group-Object {
        if ($aliases.ContainsKey([string]$_.issue)) { $aliases[[string]$_.issue] } else { [string]$_.issue }
    })
    $built = @(foreach ($g in $groups) {
        $c = $catalog | Where-Object issue -eq $g.Name
        $m = $metaByNumber[$g.Name]
        if ($m -and ([datetimeoffset]$m.created).ToOffset($zone).Year -ne $At.ToOffset($zone).Year) { continue }
        if ($m -and $m.state -eq 'closed' -and $g.Name -notin @('14416','12442','12737','13728')) { continue }

        # 人工目录直接作为已核实信号；未收录项目必须是带自荐/推荐等标记的工具投稿。
        $candidateTool = [bool]$c
        if (-not $candidateTool -and $m -and (Test-SelfIntroIssueTitle ([string]$m.title)) -and ([string]$m.title -notmatch '周刊问题|谁在招人|招聘|勘误|错误指正|错别字|404|测试|已关闭')) {
            $candidateTool = $true
        }
        # 文章 / 资料投稿产出的是可读内容而非可用软件，即使正文提到技术词也不算工具。
        if ($candidateTool -and $m -and (Test-NonToolSubmission ([string]$m.title))) { $candidateTool = $false }
        if (-not $candidateTool) { continue }

        $last = ($g.Group | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object -Descending | Select-Object -First 1).ToOffset($zone)

        # 从该 Issue 全部评论里提取源项目外链：首个作为主项目链接，其余全部列出。
        $allText = (($g.Group | ForEach-Object { [string]$_.text }) -join "`n")
        $bodyText0 = if ($m) { [string]$m.body } else { '' }
        $allLinks = Get-ExtractedLinks "$bodyText0`n$allText"
        $projectUrl = if ($allLinks.Count -gt 0) { $allLinks[0] } else { '' }

        # 分类双信号：① 人工目录 ② Issue 标题 + 正文关键词同时命中。
        $catalogSignal = [bool]$c
        $issueBody = if ($m) { (($m.body -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim() } else { '' }
        $auto = if ($m -and $m.title) { Get-CategoryFromTwoSignals -Title ([string]$m.title) -Body $issueBody } else { $null }
        if ($catalogSignal) {
            $category = $c.category
            $categoryNote = if ($auto -and $auto.Category -ne $c.category) { "自动判定为 $($auto.Category)，与目录不一致" } else { $null }
            $categoryBasis = '目录'
        } elseif ($auto) {
            $category = $auto.Category
            $categoryNote = $null
            $categoryBasis = $auto.Basis
        } elseif ($m -and $m.title) {
            $category = '待分类（名称已识别）'
            $categoryNote = if ($script:LastClassification.Reason) { $script:LastClassification.Reason } else { '标题与正文未同时命中同一分类' }
            $categoryBasis = '无'
        } else {
            $category = '待核验（身份未识别）'; $categoryNote = $null; $categoryBasis = '无'
        }
        $name = if ($m -and $m.title) { (($m.title -replace '^\[[^\]]+\]\s*','') -replace '^【[^】]+】\s*','') -replace '^(工具推荐|网站推荐)[:：]?\s*','' } elseif ($c) { $c.name } else { "待识别 #$($g.Name)" }
        $issueTitle = if ($m -and $m.title) { [string]$m.title } else { '' }
        # 完整介绍：Issue 正文（保留换行）→ 目录简介 → 评论正文，不再截断。
        $bodyFull = if ($m) { [string]$m.body } else { '' }
        if (-not $bodyFull -and $c -and $c.intro) { $bodyFull = [string]$c.intro }
        if (-not $bodyFull) { $bodyFull = (($g.Group | Select-Object -First 1).text) }
        $introPlain = if ($bodyFull) { Clear-MarkdownNoise $bodyFull } else { '' }
        $created = if ($m) { ([datetimeoffset]$m.created).ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '' }
        $status = if ($catalogSignal) {
            if ($m) { if ($categoryNote) { "已分类；$categoryNote" } else { '已分类' } } else { '已分类；投稿时间待核验' }
        } elseif ($auto) {
            '自动分类（标题+正文双信号）；待人工复核'
        } elseif ($m) {
            "名称已识别；分类待复核；$categoryNote"
        } else {
            'Issue 元数据待核验'
        }
        $issueCommentCount = if ($m -and $null -ne $m.comments) { [int]$m.comments } else { 0 }
        [pscustomobject][ordered]@{Issue="https://github.com/ruanyf/weekly/issues/$($g.Name)";工具=$name;分类=$category;介绍=$introPlain;正文=$bodyFull;链接=$allLinks;项目链接=$projectUrl;投稿时间=$created;本周最后评论=$last.ToString('yyyy-MM-dd HH:mm');评论数=$issueCommentCount;状态=$status;Issue标题=$issueTitle;分类依据=$categoryBasis}
    })
    return $built
}

function Get-ClassificationCounts {
    param([object[]]$ToolRows)
    $manualRows = @($ToolRows | Where-Object { $_.状态 -like '已分类*' })
    $autoRows = @($ToolRows | Where-Object { $_.状态 -like '自动分类*' })
    $pendingRows = @($ToolRows | Where-Object { $_.状态 -notlike '已分类*' -and $_.状态 -notlike '自动分类*' })
    $unverifiedRows = @($ToolRows | Where-Object { $_.状态 -eq 'Issue 元数据待核验' })
    [pscustomobject]@{
        Manual = $manualRows.Count
        Auto = $autoRows.Count
        Pending = $pendingRows.Count
        Unverified = $unverifiedRows.Count
    }
}

# ── 自荐口径过滤：窗口评论只统计自荐投稿 Issue 下的评论；非自荐 Issue剔除并计数。
$week = @($items | Where-Object { $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture); $dt -ge $start -and $dt -le $now -and (Test-SelfIntroIssue ([string]$_.issue)) })
$weekRows = @(Get-ToolRows -SourceItems $week -At $now)
$weekCounts = Get-ClassificationCounts -ToolRows $weekRows

$dayStart = [datetimeoffset]::new($now.Year, $now.Month, $now.Day, 0, 0, 0, $zone)
$today = @($items | Where-Object {
    $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture)
    $dt -ge $dayStart -and $dt -le $now -and (Test-SelfIntroIssue ([string]$_.issue))
})
$todayRows = @(Get-ToolRows -SourceItems $today -At $now)
$todayCounts = Get-ClassificationCounts -ToolRows $todayRows

$refresh = Get-Content -Raw "$root/data/refresh-status.json" | ConvertFrom-Json
$sync = Get-Content -Raw "$root/data/run-log.json" | ConvertFrom-Json -DateKind String
$hasSyncWindow = [bool]($sync.windowFromUtc -and $sync.windowToUtc)
$windowFrom = if ($hasSyncWindow) { [datetimeoffset]::Parse([string]$sync.windowFromUtc, [Globalization.CultureInfo]::InvariantCulture) } else { $now }
$windowTo = if ($hasSyncWindow) { [datetimeoffset]::Parse([string]$sync.windowToUtc, [Globalization.CultureInfo]::InvariantCulture) } else { $now }
$syncAllItems = if ($hasSyncWindow) {
    @($items | Where-Object { $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture); $dt -gt $windowFrom -and $dt -le $windowTo })
} else { @() }
$syncItems = @($syncAllItems | Where-Object { Test-SelfIntroIssue ([string]$_.issue) })
$excludedNonIntro = $syncAllItems.Count - $syncItems.Count

# 当日周报的主统计是本次成功同步窗口的自荐投稿增量。
$rows = @(Get-ToolRows -SourceItems $syncItems -At $windowTo)
$counts = Get-ClassificationCounts -ToolRows $rows
$autoClassified = @($rows | Where-Object { $_.状态 -like '自动分类*' })
$pending = @($rows | Where-Object { $_.状态 -notlike '已分类*' -and $_.状态 -notlike '自动分类*' })
$unverified = @($rows | Where-Object { $_.状态 -eq 'Issue 元数据待核验' })

$refreshNote = if ($refresh.rateLimited) { "GitHub Issue 接口限流；使用缓存 $($refresh.cached) 条，新增投稿时间待补核。" } else { "本次刷新 $($refresh.fetched) 条 Issue 元数据，缓存 $($refresh.cached) 条。" }
if (-not $refresh.success) { $refreshNote += " 刷新未完成：$($refresh.failureReason)；缺失 $($refresh.missingAfter) 条。" }
$syncFrom = $windowFrom.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$syncTo = $windowTo.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$syncNote = "同步窗口：$syncFrom 至 $syncTo（北京时间，左开右闭）；本次新增自荐 Issue $($syncItems.Count) 条。"
if ($excludedNonIntro -gt 0) { $syncNote += "已按自荐口径剔除非自荐 Issue $excludedNonIntro 条。" }
if ($sync.checkpointHeld) { $syncNote += ' Issue 刷新失败，检查点保留，下次重试同一窗口。' }
if ($sync.coverageGap) { $syncNote += ' 源接口窗口未覆盖完整检查点，存在历史遗漏线索。' }
$dates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object)
$snapshotFrom = if ($dates.Count -gt 0) { $dates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '暂无数据' }
$snapshotTo = if ($dates.Count -gt 0) { $dates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '暂无数据' }
$groupsByCategory = $rows | Group-Object 分类 | Sort-Object Count -Descending

# ════════════════ HTML 生成 ════════════════
function New-CardHtml {
    param($r)
    $safeName = & $esc $r.工具
    $safeCat = & $esc $r.分类
    $safeStatus = & $esc $r.状态
    $safeCreated = & $esc $r.投稿时间
    $safeLast = & $esc $r.本周最后评论
    $issueNum = ($r.Issue -replace '.*/issues/','')
    $bodyHtml = New-BodyHtml ([string]$r.正文)
    $linksHtml = ''
    if ($r.链接 -and @($r.链接).Count -gt 0) {
        $chips = foreach ($u in @($r.链接)) {
            $host_ = try { ([uri]$u).Host } catch { $u }
            $safeU = & $esc $u
            $safeHost = & $esc $host_
            "<a class=`"link-chip`" href=`"$safeU`" target=`"_blank`" rel=`"noopener`" title=`"$safeU`">↗ $safeHost</a>"
        }
        $linksHtml = "<div class=`"card-links`"><span class=`"links-label`">源项目链接（$(@($r.链接).Count)）</span><div class=`"chip-row`">" + ($chips -join '') + '</div></div>'
    }
    $statusClass = if ($r.状态 -like '已分类*') { 'st-manual' } elseif ($r.状态 -like '自动分类*') { 'st-auto' } else { 'st-pending' }
    $fullIssueTitle = if ([string]$r.Issue标题) { & $esc $r.Issue标题 } else { $safeName }
    return "<article class=`"tool-card`" data-cat=`"$safeCat`" data-issue=`"$issueNum`"><div class=`"card-head`"><span class=`"cat-badge`">$(New-CategoryIcon $r.分类 'ico-sm')$safeCat</span><span class=`"status-badge $statusClass`">$safeStatus</span></div><h3 class=`"card-title`"><a href=`"$($r.Issue)`" target=`"_blank`" rel=`"noopener`">$fullIssueTitle</a></h3><div class=`"card-meta`"><a class=`"issue-ref`" href=`"$($r.Issue)`" target=`"_blank`" rel=`"noopener`">Issue #$issueNum ↗</a><span>投稿 $safeCreated</span><span>最后评论 $safeLast</span><span>评论 $($r.评论数)</span></div><div class=`"card-body`">$bodyHtml</div>$linksHtml</article>"
}

$todayCards = foreach ($r in ($todayRows | Sort-Object 投稿时间 -Descending)) { New-CardHtml $r }
$mainCards = foreach ($r in ($rows | Sort-Object 本周最后评论 -Descending)) { New-CardHtml $r }

$pillHtml = foreach ($g in $groupsByCategory) {
    $safeG = & $esc $g.Name
    "<button type=`"button`" class=`"pill`" data-cat=`"$safeG`" aria-pressed=`"false`">$(New-CategoryIcon $g.Name 'ico-sm')$safeG <b>$($g.Count)</b></button>"
}

$lines = @('<!doctype html>','<html lang="zh-CN"><head><meta charset="utf-8">',"<meta name=""viewport"" content=""width=device-width,initial-scale=1""><title>$stamp 周刊工具统计（自荐投稿 · 每日增量）</title>",'')
$lines += @'
<style>
:root{--ink:#182a3d;--body:#3d4e60;--muted:#68788a;--line:#dbe3ea;--navy:#10243a;--teal:#0f7a72;--teal-bg:#e6f3f0;--accent:#d7fa70;--canvas:#f3f6f5;--card:#ffffff;--amber:#a8551e;--amber-bg:#fdf1e6;--grey-bg:#eef2f5}
*{box-sizing:border-box}
body{margin:0;background:var(--canvas);color:var(--ink);font:15px/1.7 system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif}
a{color:var(--teal);text-decoration:none;overflow-wrap:anywhere}
a:hover{text-decoration:underline}
.page-head{background:var(--navy);color:#f4f7f9;padding:30px 22px 26px}
.page-head .wrap{max-width:1180px;margin:0 auto}
.kicker{font-size:11px;letter-spacing:.14em;text-transform:uppercase;color:var(--accent);font-weight:800}
.page-head h1{font-size:clamp(24px,4vw,34px);margin:8px 0 10px;letter-spacing:-.02em;line-height:1.2}
.range{font-size:13px;color:#b9c6d2}
main.wrap{max-width:1180px;margin:0 auto;padding:20px 22px 44px}
.stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin:18px 0 6px}
.stat{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:12px 14px}
.stat strong{display:block;font-size:11px;color:var(--muted);font-weight:600;letter-spacing:.04em}
.stat .v{font-size:22px;font-weight:800;color:var(--navy);letter-spacing:-.02em}
.stat .s{font-size:11px;color:var(--muted)}
.note{background:#eef4f0;border:1px solid #d8e5dc;border-radius:12px;padding:12px 16px;font-size:13px;color:#42565c;margin:14px 0}
.note ul{margin:6px 0 0;padding-left:20px}
.note li{margin:3px 0}
h2{font-size:21px;margin:34px 0 12px;letter-spacing:-.02em}
.today-band{background:linear-gradient(135deg,#f2f9ee,#e8f4e3);border:1px solid #cfe6c4;border-radius:14px;padding:16px 18px;margin:0 0 8px}
.today-band p{margin:6px 0 0;font-size:13px;color:#41584a}
.toolbar{position:sticky;top:0;z-index:9;background:var(--canvas);padding:12px 0 10px;margin:0 0 6px;border-bottom:1px solid var(--line)}
.search-row{display:flex;align-items:center;gap:10px;background:var(--card);border:1px solid #c9d5dd;border-radius:11px;padding:4px 6px 4px 14px;box-shadow:0 4px 18px rgba(16,36,58,.05)}
.search-row:focus-within{border-color:var(--teal);outline:3px solid #bfe2da}
.search-row svg{flex:0 0 auto;color:#7b8a96}
.search-row input{flex:1;min-width:0;border:0;outline:0;background:transparent;padding:9px 0;font-size:15px}
.pill-row{display:flex;flex-wrap:wrap;gap:7px;margin-top:10px;align-items:center}
.pill{display:inline-flex;align-items:center;gap:5px;border:1px solid var(--line);background:var(--card);color:var(--teal);border-radius:999px;padding:5px 11px;font-size:12px;cursor:pointer;font-weight:600}
.pill b{color:var(--muted);font-weight:700}
.pill[aria-pressed="true"]{background:var(--navy);border-color:var(--navy);color:#fff}
.pill[aria-pressed="true"] b{color:var(--accent)}
.result-count{font-size:12px;color:var(--muted);margin-left:auto}
.cards{display:grid;grid-template-columns:1fr;gap:14px}
.tool-card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:16px 18px 14px;box-shadow:0 2px 10px rgba(16,36,58,.03);transition:box-shadow .15s ease,border-color .15s ease}
.tool-card:hover{border-color:#b8cbc6;box-shadow:0 10px 26px rgba(16,36,58,.08)}
.card-head{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.cat-badge{display:inline-flex;align-items:center;gap:5px;background:var(--teal-bg);color:var(--teal);font-size:12px;font-weight:750;border-radius:7px;padding:4px 9px}
.status-badge{font-size:11px;border-radius:999px;padding:4px 10px;font-weight:600}
.st-manual{background:#e8f4e3;color:#2e6d33}
.st-auto{background:var(--amber-bg);color:var(--amber)}
.st-pending{background:var(--grey-bg);color:#5a6a78}
.card-title{font-size:19px;line-height:1.35;margin:12px 0 4px;letter-spacing:-.015em}
.card-title a{color:var(--navy)}
.card-title a:hover{color:var(--teal)}
.card-meta{display:flex;flex-wrap:wrap;gap:6px 16px;font-size:12px;color:var(--muted);margin:0 0 12px}
.card-meta .issue-ref{font-weight:700}
.card-body{font-size:14px;line-height:1.75;color:var(--body);border-top:1px dashed var(--line);padding-top:12px;overflow-wrap:anywhere;word-break:break-word}.body-rich{white-space:pre-wrap}.body-rich strong{color:var(--ink);font-weight:750}.body-rich code{display:inline-block;padding:1px 5px;border:1px solid var(--line);border-radius:5px;background:#f1f5f7;color:#536475;font:12px/1.5 ui-monospace,SFMono-Regular,Consolas,monospace}.body-rich a{color:var(--teal);text-decoration:underline;text-underline-offset:2px}.body-heading{display:block;margin:12px 0 4px;color:var(--ink);font-weight:750}.body-bullet{color:var(--teal);font-weight:800}.body-rich img.body-image{display:block;max-width:100%;height:auto;margin:10px 0;border:1px solid var(--line);border-radius:8px;background:#f7f9fa}
.card-body:empty{display:none}
.card-links{margin-top:12px}
.links-label{font-size:11px;color:var(--muted);font-weight:700;letter-spacing:.04em;display:block;margin-bottom:6px}
.chip-row{display:flex;flex-wrap:wrap;gap:7px}
.link-chip{display:inline-flex;align-items:center;gap:4px;background:var(--teal-bg);border:1px solid #c8e2dc;color:var(--teal);border-radius:8px;padding:5px 10px;font-size:12px;font-weight:650}
.link-chip:hover{background:#d8eee9;text-decoration:none;border-color:var(--teal)}
.week-band{margin-top:30px;background:#f0f4f8;border:1px solid #d6e0e9;border-radius:14px;padding:16px 18px;font-size:13px;color:#3d5266}
.method{margin-top:28px;background:var(--card);border:1px solid var(--line);border-radius:14px;padding:16px 18px;font-size:13px;color:#4a5a68}
.method h2{margin:0 0 10px;font-size:16px}
.method ul{padding-left:20px;margin:8px 0}
.method li{margin:4px 0}
.gen-time{text-align:center;color:var(--muted);font-size:12px;margin-top:26px}
.ico{width:14px;height:14px;flex:0 0 auto;stroke:currentColor;stroke-width:1.8;fill:none;stroke-linecap:round;stroke-linejoin:round}
.ico-sm{width:12px;height:12px;stroke-width:2}
@media (max-width:640px){.page-head{padding:22px 16px 20px}main.wrap{padding:16px 14px 36px}.toolbar{top:0}.card-title{font-size:17px}.stats{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media (prefers-reduced-motion:reduce){*{transition-duration:.01ms!important}}
</style></head><body>
'@
$lines += "<header class=`"page-head`"><div class=`"wrap`"><div class=`"kicker`">RUANYF WEEKLY · 自荐工具统计</div><h1>$stamp 周刊工具统计（自荐投稿 · 每日增量）</h1><div class=`"range`">同步窗口：$syncFrom 至 $syncTo · 本周累计：$($start.ToString('yyyy-MM-dd HH:mm')) 起（北京时间 UTC+8）</div></div></header>"
$lines += '<main class="wrap">'
$lines += '<section class="stats" aria-label="本次同步统计">'
$lines += "<div class=`"stat`"><strong>Issue 自荐帖</strong><span class=`"v`">$($syncItems.Count)</span><span class=`"s`">条 · 窗口内（剔除 $excludedNonIntro 条非自荐）</span></div>"
$lines += "<div class=`"stat`"><strong>项目与线索</strong><span class=`"v`">$($rows.Count)</span><span class=`"s`">项 · 按 Issue 归并</span></div>"
$lines += "<div class=`"stat`"><strong>人工目录已分类</strong><span class=`"v`">$($counts.Manual)</span><span class=`"s`">项</span></div>"
$lines += "<div class=`"stat`"><strong>双信号自动分类</strong><span class=`"v`">$($counts.Auto)</span><span class=`"s`">项 · 待人工复核</span></div>"
$lines += "<div class=`"stat`"><strong>待人工复核</strong><span class=`"v`">$($counts.Pending)</span><span class=`"s`">项 · 元数据缺失 $($counts.Unverified)</span></div>"
$lines += '</section>'
$lines += "<section class=`"note`"><ul><li>$syncNote</li><li>$refreshNote</li><li>Issue 投稿快照：$($items.Count) 条，覆盖 $snapshotFrom 至 $snapshotTo（GitHub Issues API 分页拉取，无 100 条容量上限）。</li><li>统计口径：仅统计工具自荐投稿（人工目录收录，或标题带「自荐」标记且非文章/资料/勘误/招聘）；Issue 数量不等于工具数。</li></ul></section>"

$lines += '<section class="today-band"><h2 style="margin:0">今日新增（' + $now.ToString('yyyy-MM-dd') + ' 投稿）</h2>'
$lines += "<p>今日投稿 Issue：$($today.Count) 条；项目与线索：$($todayRows.Count) 项；人工 $($todayCounts.Manual) / 自动 $($todayCounts.Auto) / 待复核 $($todayCounts.Pending)。</p></section>"
if ($todayCards) {
    $lines += '<div class="cards">'
    $lines += @($todayCards)
    $lines += '</div>'
} else {
    $lines += '<p class="week-band" style="margin-top:10px">今日暂无新增自荐投稿。本节按 Issue 创建日期统计，与同步窗口口径独立。</p>'
}

$lines += '<h2>本次同步项目明细（完整自荐内容）</h2>'
$lines += '<div class="toolbar" id="toolbar"><div class="search-row"><svg class="ico ico-sm" viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7.5"/><line x1="21" y1="21" x2="16.3" y2="16.3"/></svg><input id="q" type="search" placeholder="搜索标题、正文、链接或 Issue 编号…" aria-label="搜索项目" autocomplete="off"><button id="clear" type="button" style="border:0;background:#eef2f5;border-radius:8px;padding:8px 12px;cursor:pointer;font-size:12px" disabled>清除</button></div><div class="pill-row"><button type="button" class="pill" data-cat="*" aria-pressed="true">全部 <b>' + $rows.Count + '</b></button>' + (@($pillHtml) -join '') + '<span class="result-count" id="count" aria-live="polite"></span></div></div>'
$lines += '<div class="cards" id="cards">'
$lines += @($mainCards)
$lines += '</div><p id="empty" style="display:none;color:var(--muted);font-size:13px;margin:14px 2px">没有匹配结果。清除搜索或切换分类试试。</p>'

$lines += "<section class=`"week-band`"><strong>本周累计（周一 00:00 至生成时间，自荐口径）</strong><br>本周自荐 Issue：$($week.Count) 条；项目与线索：$($weekRows.Count) 项；人工目录已分类 $($weekCounts.Manual) 项；标题+正文双信号自动分类 $($weekCounts.Auto) 项；待人工复核 $($weekCounts.Pending) 项（元数据缺失 $($weekCounts.Unverified) 项）。</section>"
$lines += '<section class="method"><h2>统计口径</h2><ul>'
$lines += '<li>数据源：GitHub Issues API（gh CLI 认证分页拉取 Issue 投稿帖；窗口按 Issue 创建时间统计），完整分页覆盖，无 RSS「最近 100 条」容量限制。</li>'
$lines += '<li>只统计自荐投稿：人工目录收录的项目，或 Issue 标题带「自荐」标记的投稿；文章自荐、资料投稿、周刊勘误、招聘与撤回项一律剔除，剔除数已在上方注明。</li>'
$lines += '<li>项目卡片展示 Issue 完整标题与正文；正文中的源项目 URL 已拆分为外链，点击在新标签页打开。</li>'
$lines += '<li>分类规则：人工目录为已核实信号；未收录项目须 Issue 标题与正文双信号命中同一分类才自动分类，单信号或冲突保留待人工复核。</li>'
$lines += '<li>投稿时间取 Issue 创建时间（北京时间）；合并重复自荐；项目链接取自 Issue 正文与自荐 Issue中提取的全部外链。</li>'
$lines += '</ul><p class="gen-time">生成时间：' + $now.ToString('yyyy-MM-dd HH:mm:ss') + ' Asia/Shanghai</p></section>'
$lines += '</main>'

# ── 客户端交互：搜索 + 分类筛选 + 计数
$lines += @'
<script>
(function(){
var q=document.getElementById('q'),clearBtn=document.getElementById('clear'),count=document.getElementById('count'),empty=document.getElementById('empty');
var grid=document.getElementById('cards'),cards=Array.prototype.slice.call(grid.querySelectorAll('.tool-card'));
var pills=Array.prototype.slice.call(document.querySelectorAll('.pill'));
var cat='*';
function apply(){
var term=(q.value||'').trim().toLowerCase();
var visible=0;
for(var i=0;i<cards.length;i++){
var c=cards[i];
var okCat=(cat==='*'||c.getAttribute('data-cat')===cat);
var hay=(c.textContent||'').toLowerCase()+(c.getAttribute('data-issue')||'');
var okQ=!term||hay.indexOf(term)>=0;
var show=okCat&&okQ;
c.style.display=show?'':'none';
if(show)visible++;
}
count.textContent=visible+' / '+cards.length+' 项';
clearBtn.disabled=!term&&cat==='*';
empty.style.display=visible?'none':'block';
}
q.addEventListener('input',apply);
clearBtn.addEventListener('click',function(){q.value='';cat='*';pills.forEach(function(p){p.setAttribute('aria-pressed',p.getAttribute('data-cat')==='*'?'true':'false')});apply();q.focus()});
pills.forEach(function(p){p.addEventListener('click',function(){cat=p.getAttribute('data-cat');pills.forEach(function(x){x.setAttribute('aria-pressed',x===p?'true':'false')});apply()})});
apply();
})();
</script>
'@
$lines += '</body></html>'
$htmlPath = "$root/reports/$stamp-tools.html"
$lines | Set-Content $htmlPath -Encoding utf8

# 结构化数据：供站点 RSS 卡片直接消费，避免从 HTML 正则解析。
$periodData = [ordered]@{
    stamp = $stamp
    title = "$stamp 周刊工具统计（自荐投稿 · 每日增量）"
    generated = $now.ToString('yyyy-MM-dd HH:mm:ss')
    syncFrom = $syncFrom
    syncTo = $syncTo
    syncNote = $syncNote
    refreshNote = $refreshNote
    excludedNonIntro = $excludedNonIntro
    counts = [ordered]@{ selfIntroPosts = $syncItems.Count; projects = $rows.Count; manual = $counts.Manual; auto = $counts.Auto; pending = $counts.Pending; unverified = $counts.Unverified }
    week = [ordered]@{ posts = $week.Count; projects = $weekRows.Count; manual = $weekCounts.Manual; auto = $weekCounts.Auto; pending = $weekCounts.Pending; unverified = $weekCounts.Unverified }
    today = [ordered]@{ date = $now.ToString('yyyy-MM-dd'); posts = $today.Count; projects = $todayRows.Count; rows = @($todayRows) }
    categories = @($groupsByCategory | ForEach-Object { [ordered]@{ name = [string]$_.Name; count = $_.Count } })
    snapshotCount = $items.Count
    snapshotFrom = $snapshotFrom
    snapshotTo = $snapshotTo
    rows = @($rows)
}
ConvertTo-Json -InputObject $periodData -Depth 6 | Set-Content "$root/data/period-current.json" -Encoding utf8
ConvertTo-Json -InputObject @($rows) -Depth 4 | Set-Content "$root/data/pending-review.json" -Encoding utf8
"SYNC_ISSUES=$($syncItems.Count) PROJECTS=$($rows.Count) CATALOG=$($counts.Manual) AUTO=$($autoClassified.Count) PENDING=$($pending.Count) WEEK_ISSUES=$($week.Count) WEEK_PROJECTS=$($weekRows.Count) WEEK_CATALOG=$($weekCounts.Manual) WEEK_AUTO=$($weekCounts.Auto) WEEK_PENDING=$($weekCounts.Pending) HTML=$htmlPath"
