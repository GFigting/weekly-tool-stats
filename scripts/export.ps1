param([int]$Year = (Get-Date).Year)

$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$reports = Join-Path $root 'reports'
New-Item -ItemType Directory -Force -Path $reports | Out-Null

$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$issues = Get-Content -Raw (Join-Path $data 'issues.json') | ConvertFrom-Json
$items = Get-Content -Raw (Join-Path $data 'items.json') | ConvertFrom-Json
$zone = [TimeSpan]::FromHours(8)

$rows = @(foreach ($c in $catalog) {
  $iss = $issues | Where-Object number -eq ([int]$c.issue)
  if (-not $iss) { continue }
  $created = ([datetimeoffset]$iss.created).ToOffset($zone)
  if ($created.Year -ne $Year) { continue }

  $aliases = @([string]$c.issue)
  switch ($c.issue) {
    '12442' { $aliases += '12447' }
    '12737' { $aliases += '12710' }
    '13728' { $aliases += '13710' }
  }
  $comments = @($items | Where-Object { $_.issue -in $aliases })
  $last = $comments | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object -Descending | Select-Object -First 1

  [pscustomobject][ordered]@{
    '分类' = $c.category
    '工具' = $c.name
    '介绍' = $c.intro
    '投稿时间（北京时间）' = $created.ToString('yyyy-MM-dd HH:mm')
    '快照内最后评论时间（北京时间）' = if ($last) { $last.ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '' }
    '快照评论数' = $comments.Count
    'Issue' = "https://github.com/ruanyf/weekly/issues/$($c.issue)"
  }
})
$rows = $rows | Sort-Object '分类', '投稿时间（北京时间）'
$rows | Export-Csv (Join-Path $reports "$Year-tools.csv") -NoTypeInformation -Encoding utf8BOM

$groups = $rows | Group-Object '分类' | Sort-Object Count -Descending
$allDates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) })
$min = ($allDates | Sort-Object | Select-Object -First 1).ToOffset($zone)
$max = ($allDates | Sort-Object -Descending | Select-Object -First 1).ToOffset($zone)

$lines = @(
  "# $Year 年工具分类与介绍：RSS 评论快照",
  '',
  '## 统计口径',
  '',
  '- 来源：http://127.0.0.1:1200/github/comments/ruanyf/weekly',
  "- 生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm')；时区：Asia/Shanghai（UTC+8）。",
  "- RSS 返回 $($items.Count) 条评论，覆盖 $($min.ToString('yyyy-MM-dd HH:mm')) 至 $($max.ToString('yyyy-MM-dd HH:mm'))。",
  '- RSS 只返回最近 100 条评论，limit/offset 参数无效；本表不是全年全量统计。',
  '- 今年口径：原始 Issue 投稿时间属于该年份；名称和介绍由 Issue 正文及快照评论交叉整理。',
  '- 按项目/套件归入一个主要类别；重复 Issue 合并；排除招聘帖、周刊勘误、撤回项和跨年旧帖。',
  '- 投稿时间是 Issue 创建时间，不是软件首发时间；最后评论时间只反映本次 RSS 快照。',
  "- 去重后共 **$($rows.Count) 个项目/套件**。",
  '',
  '## 分类统计',
  '',
  '| 分类 | 项目数 |',
  '|---|---:|'
)
foreach ($g in $groups) { $lines += "| $($g.Name) | $($g.Count) |" }
foreach ($g in $groups) {
  $lines += @('', "## $($g.Name)（$($g.Count)）", '', '| 工具 | 介绍 | 投稿时间（北京时间） | 最后评论（北京时间） |', '|---|---|---|---|')
  foreach ($r in ($g.Group | Sort-Object '快照内最后评论时间（北京时间）' -Descending)) {
    $lines += "| [$($r.工具)]($($r.Issue)) | $($r.介绍) | $($r.'投稿时间（北京时间）') | $($r.'快照内最后评论时间（北京时间）') |"
  }
}
$lines += @('', '## 备注', '', '- 作者宣称的性能、隐私和兼容性特性未经独立运行验证。')
$lines | Set-Content (Join-Path $reports "$Year-tools.md") -Encoding utf8

Write-Output ("REPORT={0} PROJECTS={1} CATEGORIES={2}" -f "$Year-tools.md", $rows.Count, $groups.Count)
