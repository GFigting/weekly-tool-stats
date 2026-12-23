param([datetimeoffset]$AsOf = [datetimeoffset]::Now)
$ErrorActionPreference = 'Stop'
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
$catalog = Import-Csv "$root/data/catalog.tsv" -Delimiter "`t"
$metadata = @(Get-Content -Raw "$root/data/issues.json" | ConvertFrom-Json)
$aliases = @{ '14417' = '14416'; '12447' = '12442'; '12710' = '12737'; '13710' = '13728' }

function Get-ToolRows {
    param([object[]]$SourceItems, [datetimeoffset]$At)

    $groups = @($SourceItems | Where-Object { -not (Test-ExcludedIssue ([string]$_.issue)) } | Group-Object {
        if ($aliases.ContainsKey([string]$_.issue)) { $aliases[[string]$_.issue] } else { [string]$_.issue }
    })
    $built = @(foreach ($g in $groups) {
        $c = $catalog | Where-Object issue -eq $g.Name
        $m = $metadata | Where-Object number -eq ([int]$g.Name) | Select-Object -First 1
        if ($m -and ([datetimeoffset]$m.created).ToOffset($zone).Year -ne $At.ToOffset($zone).Year) { continue }
        if ($m -and $m.state -eq 'closed' -and $g.Name -notin @('14416','12442','12737','13728')) { continue }

        # 人工目录直接作为已核实信号；未收录项目必须是带自荐/推荐等标记的工具投稿，
        # 再交给标题+正文双信号分类。不要按个别固定前缀判断，否则「开源/应用自荐」会漏收。
        $candidateTool = [bool]$c
        if (-not $candidateTool -and $m -and ([string]$m.title -match '自荐|推荐|投稿|Show HN') -and ([string]$m.title -notmatch '周刊问题|谁在招人|招聘|勘误|错误指正|错别字|404|测试|已关闭')) {
            $candidateTool = $true
        }
        # 文章 / 资料投稿产出的是可读内容而非可用软件，即使正文提到技术词也不算工具。
        if ($candidateTool -and $m -and (Test-NonToolSubmission ([string]$m.title))) { $candidateTool = $false }
        if (-not $candidateTool) { continue }

        $last = ($g.Group | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object -Descending | Select-Object -First 1).ToOffset($zone)
        $projectUrl = ''
        foreach ($comment in $g.Group) {
            if ($comment.text -match 'https?://[^\s"<>]+') {
                $candidate = $Matches[0]
                $na = [regex]::Match($candidate, '[^\x00-\x7F]')
                if ($na.Success) { $candidate = $candidate.Substring(0, $na.Index) }
                $candidate = $candidate.TrimEnd(')',']','.',',',';', '。','，','、','；','：','？','！','（','）','【','】','《','》','·','…')
                if ($candidate -notmatch 'github\.com/ruanyf/weekly/(issues|pull)' -and $candidate -notmatch 'github\.com/notifications/') { $projectUrl = $candidate; break }
            }
        }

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
        # 介绍优先级：Issue 正文 → 目录简介 → 评论正文。
        $bodyText = if ($m) { Clear-MarkdownNoise ((($m.body -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim()) } else { '' }
        if (-not $bodyText -and $c -and $c.intro) { $bodyText = [string]$c.intro }
        $commentText = (($g.Group | Select-Object -First 1).text -replace '\s+', ' ').Trim()
        $introSource = if ($bodyText) { $bodyText } else { $commentText }
        $intro = $introSource.Substring(0, [Math]::Min(300, $introSource.Length))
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
        [pscustomobject][ordered]@{Issue="https://github.com/ruanyf/weekly/issues/$($g.Name)";工具=$name;分类=$category;介绍=$intro;项目链接=$projectUrl;投稿时间=$created;本周最后评论=$last.ToString('yyyy-MM-dd HH:mm');评论数=$g.Count;状态=$status;Issue标题=$issueTitle;分类依据=$categoryBasis}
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

$week = @($items | Where-Object { $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture); $dt -ge $start -and $dt -le $now })
$weekRows = @(Get-ToolRows -SourceItems $week -At $now)
$weekCounts = Get-ClassificationCounts -ToolRows $weekRows

# 今日新增：按 Issue 创建日期取北京时间当天，而不是按评论时间。
# 这样「今天投稿的工具」与同步窗口解耦：窗口跨零点时，前一天投稿、今天才有评论的工具
# 不会混进今日新增；今天投稿、明天才有评论的工具也不会被漏掉。
$dayStart = [datetimeoffset]::new($now.Year, $now.Month, $now.Day, 0, 0, 0, $zone)
$today = @($items | Where-Object {
    $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture)
    $dt -ge $dayStart -and $dt -le $now
})
$todayRows = @(Get-ToolRows -SourceItems $today -At $now)
$todayCounts = Get-ClassificationCounts -ToolRows $todayRows

$refresh = Get-Content -Raw "$root/data/refresh-status.json" | ConvertFrom-Json
$sync = Get-Content -Raw "$root/data/run-log.json" | ConvertFrom-Json -DateKind String
$hasSyncWindow = [bool]($sync.windowFromUtc -and $sync.windowToUtc)
$windowFrom = if ($hasSyncWindow) { [datetimeoffset]::Parse([string]$sync.windowFromUtc, [Globalization.CultureInfo]::InvariantCulture) } else { $now }
$windowTo = if ($hasSyncWindow) { [datetimeoffset]::Parse([string]$sync.windowToUtc, [Globalization.CultureInfo]::InvariantCulture) } else { $now }
$syncItems = if ($hasSyncWindow) {
    @($items | Where-Object { $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture); $dt -gt $windowFrom -and $dt -le $windowTo })
} else { @() }

# 当日周报的主统计是本次成功同步窗口的增量，避免周一 00:00 周界重置时
# 把周日同步到的评论漏出周报；本周累计仍单独列出，便于连续查看。
$rows = @(Get-ToolRows -SourceItems $syncItems -At $windowTo)
$counts = Get-ClassificationCounts -ToolRows $rows
$autoClassified = @($rows | Where-Object { $_.状态 -like '自动分类*' })
$pending = @($rows | Where-Object { $_.状态 -notlike '已分类*' -and $_.状态 -notlike '自动分类*' })
$unverified = @($rows | Where-Object { $_.状态 -eq 'Issue 元数据待核验' })

$refreshNote = if ($refresh.rateLimited) { "GitHub Issue 接口限流；使用缓存 $($refresh.cached) 条，新增投稿时间待补核。" } else { "本次刷新 $($refresh.fetched) 条 Issue 元数据，缓存 $($refresh.cached) 条。" }
if (-not $refresh.success) { $refreshNote += " 刷新未完成：$($refresh.failureReason)；缺失 $($refresh.missingAfter) 条。" }
$syncFrom = $windowFrom.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$syncTo = $windowTo.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
$syncNote = "同步窗口：$syncFrom 至 $syncTo（北京时间，左开右闭）；本次新增评论 $($sync.fetchedCount) 条。"
if ($sync.checkpointHeld) { $syncNote += ' Issue 刷新失败，检查点保留，下次重试同一窗口。' }
if ($sync.coverageGap) { $syncNote += ' RSS 最近 100 条窗口未覆盖完整检查点，存在历史遗漏线索。' }
$dates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object)
$groupsByCategory = $rows | Group-Object 分类 | Sort-Object Count -Descending
$esc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
$lines = @('<!doctype html>','<html lang="zh-CN"><head><meta charset="utf-8">',"<meta name=""viewport"" content=""width=device-width,initial-scale=1""><title>$stamp 周刊工具统计（每日增量）</title>",'')
$lines += '<style>body{font:16px/1.65 system-ui,"Microsoft YaHei",sans-serif;max-width:1200px;margin:32px auto;padding:0 18px;color:#202124}h1{font-size:30px}h2{font-size:22px;margin-top:28px}table{border-collapse:collapse;width:100%;margin:16px 0 30px}th,td{border:1px solid #d9dee7;padding:9px 11px;text-align:left;vertical-align:top}th{background:#f3f6fa}a{color:#1769aa;overflow-wrap:anywhere}.muted{color:#596579}.pill{white-space:nowrap}.week{margin-top:34px;padding:14px 18px;background:#f5f7f9;border:1px solid #d9dee7;border-radius:8px}.today{margin:22px 0 8px;padding:14px 18px;background:#f2f8f4;border:1px solid #cfe3d5;border-radius:8px}.today h2{margin-top:4px}.ico{width:14px;height:14px;vertical-align:-2px;margin-right:5px;stroke:currentColor;stroke-width:1.8;fill:none;stroke-linecap:round;stroke-linejoin:round}.ico-sm{width:12px;height:12px;vertical-align:-1px;margin-right:4px}</style></head><body>'
$lines += "<h1>$stamp 周刊工具统计（每日增量）</h1><p class=""muted"">本次同步窗口：$syncFrom 至 $syncTo；本周累计区间：$($start.ToString('yyyy-MM-dd HH:mm')) 至 $($now.ToString('yyyy-MM-dd HH:mm'))（北京时间 UTC+8）</p>"
$lines += "<ul><li>本次同步 RSS Issue：$($syncItems.Count) 条；工具项目及线索：$($rows.Count) 项。</li><li>人工目录已分类：$($counts.Manual) 项；标题+正文双信号自动分类：$($counts.Auto) 项；待人工复核：$($counts.Pending) 项（其中 Issue 元数据缺失 $($counts.Unverified) 项）。</li><li>Issue RSS 快照：$($items.Count) 条，覆盖 $($dates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm')) 至 $($dates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm'))。</li><li>$syncNote</li><li>$refreshNote</li><li>Issue RSS 仅提供最近 100 条 Issue；Issue 数量不等于工具数，线索数量不等同于全部新增投稿。</li></ul>"
$lines += "<section class=`"today`"><h2>今日新增（$($now.ToString('yyyy-MM-dd')) 投稿）</h2><p>今日投稿的 Issue：$($today.Count) 条；工具项目及线索：$($todayRows.Count) 项。人工目录已分类：$($todayCounts.Manual) 项；标题+正文双信号自动分类：$($todayCounts.Auto) 项；待人工复核：$($todayCounts.Pending) 项（其中 Issue 元数据缺失 $($todayCounts.Unverified) 项）。</p>"
if ($todayRows.Count -gt 0) {
    $lines += '<table><thead><tr><th>工具 / Issue</th><th>分类</th><th>介绍</th><th>投稿时间<br>北京时间</th><th>状态</th></tr></thead><tbody>'
    foreach ($r in ($todayRows | Sort-Object 投稿时间 -Descending)) {
        $todayIssueLink = "<a href=""$($r.Issue)"">$(& $esc $r.工具)</a>"
        $lines += "<tr><td>$todayIssueLink<br><span class=""muted"">#$($r.Issue -replace '.*/','')</span></td><td>$(New-CategoryIcon $r.分类 'ico')$(& $esc $r.分类)</td><td>$(& $esc $r.介绍)</td><td class=""pill"">$(& $esc $r.投稿时间)</td><td>$(& $esc $r.状态)</td></tr>"
    }
    $lines += '</tbody></table>'
} else {
    $lines += '<p class="muted">今日暂无新增工具投稿。本节按 Issue 创建日期统计，与上方同步窗口口径独立。</p>'
}
$lines += '</section>'
$lines += '<h2>本次同步分类线索统计</h2><table><thead><tr><th>分类</th><th>项目数</th></tr></thead><tbody>'
foreach ($g in $groupsByCategory) { $lines += "<tr><td>$(New-CategoryIcon $g.Name 'ico')$(& $esc $g.Name)</td><td>$($g.Count)</td></tr>" }
$lines += '</tbody></table><h2>本次同步项目明细</h2><table><thead><tr><th>工具 / Issue</th><th>分类</th><th>介绍</th><th>项目相关链接</th><th>投稿时间<br>北京时间</th><th>最后评论<br>北京时间</th><th>状态</th></tr></thead><tbody>'
foreach ($r in ($rows | Sort-Object 本周最后评论 -Descending)) {
    $issueLink = "<a href=""$($r.Issue)"">$(& $esc $r.工具)</a>"
    $projectLink = if ($r.项目链接) { "<a href=""$(& $esc $r.项目链接)"">项目主页 / 链接</a>" } else { '<span class="muted">评论中未提取到项目链接</span>' }
    $lines += "<tr><td>$issueLink<br><span class=""muted"">#$($r.Issue -replace '.*/','')</span></td><td>$(New-CategoryIcon $r.分类 'ico')$(& $esc $r.分类)</td><td>$(& $esc $r.介绍)</td><td>$projectLink</td><td class=""pill"">$(& $esc $r.投稿时间)</td><td class=""pill"">$(& $esc $r.本周最后评论)</td><td>$(& $esc $r.状态)</td></tr>"
}
$lines += '</tbody></table>'
$lines += "<section class=`"week`"><h2>本周累计（周一 00:00 至生成时间）</h2><p>本周 Issue：$($week.Count) 条；工具项目及线索：$($weekRows.Count) 项。人工目录已分类：$($weekCounts.Manual) 项；标题+正文双信号自动分类：$($weekCounts.Auto) 项；待人工复核：$($weekCounts.Pending) 项（其中 Issue 元数据缺失 $($weekCounts.Unverified) 项）。</p></section>"
$lines += '<h2>统计口径</h2><p>主统计覆盖本次成功同步窗口的 Issue RSS 增量；本周累计按北京时间周一 00:00 至生成时间另列，两者按 Issue 创建时间统计。数据源为 ruanyf/weekly Issue RSS 与本地 Issue 元数据缓存。Issue 时间为创建时间；合并重复自荐；招聘、勘误、非工具反馈及撤回项排除。项目相关链接取本次同步评论正文中第一个非周刊 Issue/通知链接；实际类别与介绍需以 Issue 正文复核。RSS 和 GitHub API 的覆盖限制已在上方注明。</p><p class="muted">生成时间：{0} Asia/Shanghai</p></body></html>' -f $now.ToString('yyyy-MM-dd HH:mm:ss')
$htmlPath = "$root/reports/$stamp-tools.html"
$lines | Set-Content $htmlPath -Encoding utf8
ConvertTo-Json -InputObject @($rows) -Depth 4 | Set-Content "$root/data/pending-review.json" -Encoding utf8
"SYNC_COMMENTS=$($syncItems.Count) PROJECTS=$($rows.Count) CATALOG=$($counts.Manual) AUTO=$($autoClassified.Count) PENDING=$($pending.Count) WEEK_COMMENTS=$($week.Count) WEEK_PROJECTS=$($weekRows.Count) WEEK_CATALOG=$($weekCounts.Manual) WEEK_AUTO=$($weekCounts.Auto) WEEK_PENDING=$($weekCounts.Pending) HTML=$htmlPath"
