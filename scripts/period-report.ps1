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
$week = @($items | Where-Object { $dt = [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture); $dt -ge $start -and $dt -le $now })
$groups = $week | Where-Object { -not (Test-ExcludedIssue ([string]$_.issue)) } | Group-Object { if ($aliases.ContainsKey([string]$_.issue)) { $aliases[[string]$_.issue] } else { [string]$_.issue } }
$rows = @(foreach ($g in $groups) {
    $c = $catalog | Where-Object issue -eq $g.Name
    $m = $metadata | Where-Object number -eq ([int]$g.Name) | Select-Object -First 1
    if ($m -and ([datetimeoffset]$m.created).ToOffset($zone).Year -ne $now.Year) { continue }
    if ($m -and $m.state -eq 'closed' -and $g.Name -notin @('14416','12442','12737','13728')) { continue }
    if ($m -and $m.title -match '招聘|勘误|错误指正|开源自荐|项目自荐|工具自荐|工具推荐|网站自荐|资源自荐|创意自荐') { $candidateTool = $true } else { $candidateTool = $false }
    if ($m -and -not $candidateTool -and -not $c) { continue }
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
$autoClassified = @($rows | Where-Object { $_.状态 -like '自动分类*' })
$pending = @($rows | Where-Object { $_.状态 -notlike '已分类*' -and $_.状态 -notlike '自动分类*' })
$unverified = @($rows | Where-Object { $_.状态 -eq 'Issue 元数据待核验' })
$refresh = Get-Content -Raw "$root/data/refresh-status.json" | ConvertFrom-Json
$sync = Get-Content -Raw "$root/data/run-log.json" | ConvertFrom-Json
$refreshNote = if ($refresh.rateLimited) { "GitHub Issue 接口限流；使用缓存 $($refresh.cached) 条，新增投稿时间待补核。" } else { "本次刷新 $($refresh.fetched) 条 Issue 元数据，缓存 $($refresh.cached) 条。" }
if (-not $refresh.success) { $refreshNote += " 刷新未完成：$($refresh.failureReason)；缺失 $($refresh.missingAfter) 条。" }
$syncFrom = if ($sync.windowFromUtc) { ([datetimeoffset]$sync.windowFromUtc).ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss') } else { '未记录' }
$syncTo = if ($sync.windowToUtc) { ([datetimeoffset]$sync.windowToUtc).ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss') } else { '未记录' }
$syncNote = "同步窗口：$syncFrom 至 $syncTo（北京时间，左开右闭）；本次新增评论 $($sync.fetchedCount) 条。"
if ($sync.checkpointHeld) { $syncNote += ' Issue 刷新失败，检查点保留，下次重试同一窗口。' }
if ($sync.coverageGap) { $syncNote += ' RSS 最近 100 条窗口未覆盖完整检查点，存在历史遗漏线索。' }
$dates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object)
$groupsByCategory = $rows | Group-Object 分类 | Sort-Object Count -Descending
$esc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
$lines = @('<!doctype html>','<html lang="zh-CN"><head><meta charset="utf-8">',"<meta name=""viewport"" content=""width=device-width,initial-scale=1""><title>$stamp 周刊工具统计</title>",'')
$lines += '<style>body{font:16px/1.65 system-ui,"Microsoft YaHei",sans-serif;max-width:1200px;margin:32px auto;padding:0 18px;color:#202124}h1{font-size:30px}table{border-collapse:collapse;width:100%;margin:16px 0 30px}th,td{border:1px solid #d9dee7;padding:9px 11px;text-align:left;vertical-align:top}th{background:#f3f6fa}a{color:#1769aa;overflow-wrap:anywhere}.muted{color:#596579}.pill{white-space:nowrap}</style></head><body>'
$lines += "<h1>$stamp 周刊工具统计</h1><p class=""muted"">本周区间：$($start.ToString('yyyy-MM-dd HH:mm')) 至 $($now.ToString('yyyy-MM-dd HH:mm'))（北京时间 UTC+8）</p>"
$lines += "<ul><li>本周 RSS 评论：$($week.Count) 条；工具项目及线索：$($rows.Count) 项。</li><li>人工目录已分类：$(@($rows | Where-Object { $_.状态 -like '已分类*' }).Count) 项；标题+正文双信号自动分类：$($autoClassified.Count) 项；待人工复核：$($pending.Count) 项（其中 Issue 元数据缺失 $($unverified.Count) 项）。</li><li>RSS 快照：$($items.Count) 条，覆盖 $($dates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm')) 至 $($dates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm'))。</li><li>$syncNote</li><li>$refreshNote</li><li>RSS 仅提供最近 100 条评论；评论数不等于新增工具数，线索数量不等同于全部新增投稿。</li></ul>"
$lines += '<h2>分类线索统计</h2><table><thead><tr><th>分类</th><th>项目数</th></tr></thead><tbody>'
foreach ($g in $groupsByCategory) { $lines += "<tr><td>$(& $esc $g.Name)</td><td>$($g.Count)</td></tr>" }
$lines += '</tbody></table><h2>项目明细</h2><table><thead><tr><th>工具 / Issue</th><th>分类</th><th>介绍</th><th>项目相关链接</th><th>投稿时间<br>北京时间</th><th>最后评论<br>北京时间</th><th>状态</th></tr></thead><tbody>'
foreach ($r in ($rows | Sort-Object 本周最后评论 -Descending)) {
    $issueLink = "<a href=""$($r.Issue)"">$(& $esc $r.工具)</a>"
    $projectLink = if ($r.项目链接) { "<a href=""$(& $esc $r.项目链接)"">项目主页 / 链接</a>" } else { '<span class="muted">评论中未提取到项目链接</span>' }
    $lines += "<tr><td>$issueLink<br><span class=""muted"">#$($r.Issue -replace '.*/','')</span></td><td>$(& $esc $r.分类)</td><td>$(& $esc $r.介绍)</td><td>$projectLink</td><td class=""pill"">$(& $esc $r.投稿时间)</td><td class=""pill"">$(& $esc $r.本周最后评论)</td><td>$(& $esc $r.状态)</td></tr>"
}
$lines += '</tbody></table><h2>统计口径</h2><p>数据源为 ruanyf/weekly 评论 RSS 与本地 Issue 元数据缓存。Issue 时间为创建时间；合并重复自荐；招聘、勘误、非工具反馈及撤回项排除。项目相关链接取本周 RSS 评论正文中第一个非周刊 Issue/通知链接；实际类别与介绍需以 Issue 正文复核。RSS 和 GitHub API 的覆盖限制已在上方注明。</p><p class="muted">生成时间：{0} Asia/Shanghai</p></body></html>' -f $now.ToString('yyyy-MM-dd HH:mm:ss')
$htmlPath = "$root/reports/$stamp-tools.html"
$lines | Set-Content $htmlPath -Encoding utf8
$rows | ConvertTo-Json -Depth 4 | Set-Content "$root/data/pending-review.json" -Encoding utf8
"WEEK_COMMENTS=$($week.Count) PROJECTS=$($rows.Count) CATALOG=$(@($rows | Where-Object { $_.状态 -like '已分类*' }).Count) AUTO=$($autoClassified.Count) PENDING=$($pending.Count) HTML=$htmlPath"
