param([int]$Year = (Get-Date).Year)

$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$reports = Join-Path $root 'reports'
New-Item -ItemType Directory -Force -Path $reports | Out-Null

$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$issues  = Get-Content -Raw (Join-Path $data 'issues.json') | ConvertFrom-Json
$items   = Get-Content -Raw (Join-Path $data 'items.json') | ConvertFrom-Json
$zone    = [TimeSpan]::FromHours(8)

# ── 只抓当年（或传入的年份）的项目
$rows = @(foreach ($c in $catalog) {
    $iss = $issues | Where-Object number -eq ([int]$c.issue)
    if (-not $iss) { continue }
    $created = ([datetimeoffset]$iss.created).ToOffset($zone)
    if ($created.Year -ne $Year) { continue }

    # ── 别名合并（12442↔12447 等）
    $aliases = @([string]$c.issue)
    switch ($c.issue) {
        '12442' { $aliases += '12447' }
        '12737' { $aliases += '12710' }
        '13728' { $aliases += '13710' }
    }
    $comments = @($items | Where-Object { $_.issue -in $aliases })
    $last = $comments | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } |
              Sort-Object -Descending | Select-Object -First 1

    [pscustomobject][ordered]@{
        '分类'    = $c.category
        '工具'    = if ($iss.title) { $iss.title -replace '^\[[^\]]+\]\s*', '' -replace '^【[^】]+】\s*', '' } else { $c.name }
        '介绍'    = if ($iss.body) { $text = ([string]$iss.body -replace '<[^>]+>', ' ' -replace '\s+', ' ').Trim(); $text.Substring(0, [Math]::Min(300, $text.Length)) } else { $c.intro }
        'Issue'   = "https://github.com/ruanyf/weekly/issues/$($c.issue)"
        '投稿时间（北京时间）' = $created.ToString('yyyy-MM-dd HH:mm')
        'lastComment' = if ($last) { $last.ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '' }
        'commentCount' = $comments.Count
    }
})
# ── 依分类、最后评论时间排序
$rows = $rows | Sort-Object '分类', 'lastComment' -Descending

# ── HTML 報告 (取代 CSV)
$html = @()
$html += "<!DOCTYPE html>"
$html += "<html lang='zh-CN'>"
$html += "<head>"
$html += "<meta charset='UTF-8'>"
$html += "<title>《 ruanyf/weekly 》 $Year 年工具分类与介绍</title>"
$html += "<style>"
$html += "body {font-family: 'Microsoft YaHei', sans-serif; margin:2rem;}"
$html += "h1 {border-bottom:1px solid #ccc; padding-bottom:0.5rem;}"
$html += "table {border-collapse:collapse; width:100%; margin-top:1rem;}"
$html += "th, td {border:1px solid #ddd; padding:0.5rem; text-align:left;}"
$html += "th {background:#f5f5f5;}"
$html += ".tag {display:inline-block;background:#e2e8f0;padding:2px 4px;margin:1px;border-radius:3px;}"
$html += "</style>"
$html += "</head>"
$html += "<body>"

$html += "<h1> $Year 年工具分类与介绍：RSS 评论快照</h1>"

# ── 统计口径
$html += "<p><b>来源：</b> http://127.0.0.1:1200/github/comments/ruanyf/weekly</p>"
$html += "<p><b>抓取日期：</b> $(Get-Date -Format 'yyyy-MM-dd HH:mm')；时区：Asia/Shanghai（UTC+8）。</p>"
$allDates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object)
$min = if ($allDates.Count -gt 0) { $allDates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '无评论数据' }
$max = if ($allDates.Count -gt 0) { $allDates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '无评论数据' }
$html += "<p><b> RSS 评论快照：</b> $($items.Count) 条；覆盖 $min 至 $max。</p>"
$html += "<p><b>口径：</b> 今年口径：原始 Issue 投稿时间属于该年份；名称和介绍由 Issue 正文及快照评论交叉整理。<br>"
$html += "- 按项目/套件归入一个主要类别；重复 Issue 合并；排除招聘帖、周刊勘误、撤回项和跨年旧帖。<br>"
$html += "- 投稿时间是 Issue 创建时间，不是软件首发时间；最后评论时间只反映本次 RSS 快照。</p>"

# ── 分类统计表
$groups = $rows | Group-Object '分类' | Sort-Object Count -Descending
$html += "<h2>分类统计</h2>"
$html += "<table><tr><th>分类</th><th>项目数</th></tr>"
foreach ($g in $groups) {
    $html += "<tr><td>$($g.Name)</td><td align='right'>$($g.Count)</td></tr>"
}
$html += "</table>"

# ── 项目明细表（含「项目链接」列）
$html += "<h2>项目明细</h2>"
$html += "<table><tr><th>工具</th><th>分类</th><th>介绍</th><th>投稿时间（北京时间）</th><th>最后评论（北京时间）</th><th>项目链接</th></tr>"
# 先从 enriched-urls.csv 读取每个 issue 的首个 URL
$urlMap = @{}
$urlCsvData = Import-Csv (Join-Path $data 'enriched-urls.csv') -Delimiter "," -ErrorAction SilentlyContinue
foreach ($u in $urlCsvData) {
    # CSV 的 issue 列可能是编号或完整 URL，这里统一转为编号（提取数字）
    $num = if ($u.issue -match '(\d+)') { [int]$Matches[1] } else { [int]$u.issue }
    $urlMap[$num] = $u.firstUrl
}
foreach ($r in ($rows | Sort-Object '分类', 'lastComment' -Descending)) {
    # 从 URL 中提取编号（如 https://github.com/ruanyf/weekly/issues/14089 -> 14089）
    $issueNum = ($r.Issue -replace '.*/issues/(\d+)', '$1')
    $firstUrl = $urlMap[[int]$issueNum]   # 可能为 $null
    $html += "<tr>"
    $nameHtml = [System.Net.WebUtility]::HtmlEncode([string]$r.工具)
    $html += "<td><a href='$($r.Issue)' target='_blank'>$nameHtml</a></td>"
    $html += "<td>$($r.分类)</td>"
    # 簡單转义介绍中的 HTML（实际可以用更完善的库）
    $introHtml = $r.介绍 -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;'
    $html += "<td>$introHtml</td>"
    $html += "<td>$( $r.'投稿时间（北京时间）' )</td>"
    $html += "<td>$( $r.lastComment )</td>"
    # 如果有链接则显示，否则留空
    if ($firstUrl) {
        $html += "<td><a href='$firstUrl' target='_blank'>$firstUrl</a></td>"
    } else {
        $html += "<td></td>"
    }
    $html += "</tr>"
}
$html += "</table>"

$html += "<hr>"
$html += "<p><i>— 数据口径说明 —</i></p>"
$html += "<ul>"
$html += "<li>RSS 只返回最近 100 条评论，limit/offset 参数无效；本报告不是全年全量统计。</li>"
$html += "<li>时间统一为北京时间 Asia/Shanghai（UTC+8）；投稿时间取 Issue 创建时间。</li>"
$html += "<li>重复 Issue 已合并，排除招聘帖、周刊勘误、撤回项和跨年旧帖。</li>"
$html += "<li>项目链接来源：从每条 RSS 评论正文首个 `https?://[^\\s<>]+` 自动提取；若为 GitHub Issue 链接则留空。</li>"
$html += "</ul>"

$html += "</body>"
$html += "</html>"

# ── 把 HTML 写入檔案
$htmlPath = Join-Path $reports "$Year-tools.html"
($html -join "`n") | Set-Content -Path $htmlPath -Encoding utf8
Write-Output ("HTML 報告已生成：$htmlPath (共 $($rows.Count) 个项目)")
