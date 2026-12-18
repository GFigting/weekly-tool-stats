param(
  [string]$BaseUrl = ''
)

$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root   = Split-Path -Parent $PSScriptRoot
$data   = Join-Path $root 'data'
$reports= Join-Path $root 'reports'
$docs   = Join-Path $root 'docs'
$weekly = Join-Path $docs 'weekly'
New-Item -ItemType Directory -Force -Path $weekly | Out-Null

# ── 站点根地址：默认从 git remote 推导，可显式传入 -BaseUrl
if (-not $BaseUrl) {
  $remote = (git -C $root remote get-url origin 2>$null)
  if ($remote -match 'github\.com[:/]([^/]+)/([^/]+?)(\.git)?$') {
    $BaseUrl = "https://$($Matches[1]).github.io/$($Matches[2])/"
  } else {
    $BaseUrl = 'https://GFigting.github.io/weekly-tool-stats/'
  }
}
if (-not $BaseUrl.EndsWith('/')) { $BaseUrl += '/' }

$zone = [TimeSpan]::FromHours(8)
$esc  = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
$invCulture = [Globalization.CultureInfo]::InvariantCulture
# RFC822 日期需英文缩写，显式指定 InvariantCulture
$rfc822 = { param($dt) $dt.ToOffset($zone).ToString('ddd, dd MMM yyyy HH:mm:ss', $invCulture) + ' +0800' }

# ── 链接清理：评论中提取的 URL 常带中文标点尾巴，如 https://githalo.dev/（含
$trimChars = @(')',']','.',',',';', '。','，','、','；','：','？','！','（','）','【','】','《','》','·','…')
function Trim-UrlEnd([string]$u) {
  $na = [regex]::Match([string]$u, '[^\x00-\x7F]')
  if ($na.Success) { $u = $u.Substring(0, $na.Index) }
  return ([string]$u).TrimEnd([char[]]$trimChars)
}
function Clean-Links([string]$html) {
  try {
    return [regex]::Replace($html, '(<a href=")(https?://[^"]+)(")', {
      param($m)
      $u = [System.Net.WebUtility]::HtmlDecode($m.Groups[2].Value)
      $u = Trim-UrlEnd $u
      "$($m.Groups[1].Value)$([System.Net.WebUtility]::HtmlEncode($u))$($m.Groups[3].Value)"
    })
  } catch { return $html }
}

# ── 读取数据快照
$catalog = @(Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8)
$items   = @(Get-Content -Raw (Join-Path $data 'items.json') -Encoding utf8 | ConvertFrom-Json)
$issues  = @(Get-Content -Raw (Join-Path $data 'issues.json') -Encoding utf8 | ConvertFrom-Json)
$refresh = Get-Content -Raw (Join-Path $data 'refresh-status.json') -Encoding utf8 | ConvertFrom-Json

# ── 收集历史每日周报（排除年度报告与测试文件）
$daily = @(Get-ChildItem -Path $reports -Filter '*-tools.html' -File |
  Where-Object { $_.BaseName -match '^\d{4}-\d{2}-\d{2}-tools$' } |
  Sort-Object Name -Descending)

$dailyMeta = foreach ($f in $daily) {
  $html = Get-Content -Raw $f.FullName -Encoding utf8
  $title = if ($html -match '<h1>([^<]+)</h1>') { $Matches[1].Trim() } else { $f.BaseName }
  $summary = ''
  if ($html -match '<li>本周 RSS 评论：([^<]+)') { $summary = $Matches[1].Trim() }
  $generated = $null
  if ($html -match '生成时间：(\d{4}-\d{2}-\d{2})[ T]?(\d{2}:\d{2}(?::\d{2})?)') {
    $hh = [int]$Matches[2].Substring(0,2)
    $mm = [int]$Matches[2].Substring(3,2)
    $ss = if ($Matches[2].Length -ge 8) { [int]$Matches[2].Substring(6,2) } else { 0 }
    $generated = [datetimeoffset]::new(
      [int]$Matches[1].Substring(0,4),[int]$Matches[1].Substring(5,2),[int]$Matches[1].Substring(8,2),
      $hh,$mm,$ss,$zone)
  } else {
    $generated = [datetimeoffset]::new([int]$f.BaseName.Substring(0,4),[int]$f.BaseName.Substring(5,2),[int]$f.BaseName.Substring(8,2),9,12,0,$zone)
  }
  [pscustomobject]@{ File=$f; Name=$f.BaseName; Date=$f.BaseName.Substring(0,10); Title=$title; Summary=$summary; Generated=$generated }
}

# ── 复制历史周报到 docs/weekly/（并清理链接）
foreach ($m in $dailyMeta) {
  $raw = Get-Content -Raw $m.File.FullName -Encoding utf8
  Set-Content -Path (Join-Path $weekly "$($m.Name).html") -Value (Clean-Links $raw) -Encoding utf8
}

# ── 年度目录：按分类分组（catalog 已人工整理）
$catRows = foreach ($c in $catalog) {
  $iss = $issues | Where-Object number -eq ([int]$c.issue) | Select-Object -First 1
  [pscustomobject]@{
    Category = $c.category
    Name     = $c.name
    Intro    = $c.intro
    Issue    = "https://github.com/ruanyf/weekly/issues/$($c.issue)"
    Created  = if ($iss) { ([datetimeoffset]$iss.created).ToOffset($zone).ToString('yyyy-MM-dd') } else { '' }
  }
}
$catGroups = $catRows | Group-Object Category | Sort-Object Count -Descending

# ── RSS 快照覆盖与统计
$allDates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object)
$snapMin = if ($allDates.Count) { $allDates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '-' }
$snapMax = if ($allDates.Count) { $allDates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '-' }

$latest = $dailyMeta | Select-Object -First 1
$rateNote = if ($refresh.rateLimited) { "GitHub Issue 接口限流（403），使用缓存 $($refresh.cached) 条元数据。" } else { "本次刷新 $($refresh.fetched) 条 Issue 元数据，缓存 $($refresh.cached) 条。" }

# ── 样式表
$css = @'
:root{--ink:#1f2933;--muted:#6b7280;--line:#e5e7eb;--accent:#1769aa;--bg:#f8fafc}
*{box-sizing:border-box}
body{font:16px/1.65 system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif;margin:0;color:var(--ink);background:#fff}
.wrap{max-width:1100px;margin:0 auto;padding:0 20px 60px}
header{background:var(--bg);border-bottom:1px solid var(--line);padding:28px 0 22px;margin-bottom:28px}
header .wrap{display:flex;flex-wrap:wrap;align-items:center;gap:16px;justify-content:space-between;padding-bottom:0}
h1{font-size:28px;margin:0;line-height:1.2}
h2{font-size:21px;margin:34px 0 12px;padding-bottom:6px;border-bottom:1px solid var(--line)}
h3{font-size:17px;margin:18px 0 8px}
a{color:var(--accent);text-decoration:none;overflow-wrap:anywhere}
a:hover{text-decoration:underline}
.sub{color:var(--muted);font-size:14px}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:14px;margin:18px 0}
.card{background:var(--bg);border:1px solid var(--line);border-radius:10px;padding:16px 18px}
.card .num{font-size:28px;font-weight:700;color:var(--accent)}
.card .lab{color:var(--muted);font-size:13px}
table{border-collapse:collapse;width:100%;margin:10px 0}
th,td{border:1px solid var(--line);padding:9px 12px;text-align:left;vertical-align:top;font-size:14px}
th{background:var(--bg)}
.muted{color:var(--muted)}
.pill{white-space:nowrap}
ul.report-list{list-style:none;padding:0;margin:0}
ul.report-list li{border:1px solid var(--line);border-radius:10px;padding:12px 16px;margin-bottom:10px}
ul.report-list li .date{font-weight:600}
footer{margin-top:44px;padding-top:16px;border-top:1px solid var(--line);color:var(--muted);font-size:13px}
.badge{display:inline-block;background:#eef2ff;color:#3730a3;border-radius:999px;padding:2px 10px;font-size:12px;margin-left:8px}
.skip-link{position:absolute;left:-9999px;top:auto}.skip-link:focus{left:12px;top:12px;z-index:20;background:#fff;padding:10px;border:2px solid var(--accent)}
.category-table a{display:block;color:var(--ink)}.category-table tr:hover td{background:#f4f8fc}
.directory-tools{position:sticky;top:0;z-index:5;background:rgba(255,255,255,.97);backdrop-filter:blur(10px);padding:12px 0;border-bottom:1px solid var(--line)}
.search-row{display:flex;gap:10px;align-items:center}.search-row input{flex:1;min-width:0;font:inherit;padding:10px 13px;border:1px solid #cbd5e1;border-radius:8px}.search-row input:focus{outline:3px solid #bfdbfe;border-color:var(--accent)}
.search-row button,.filter-chip{font:inherit;border:1px solid #cbd5e1;border-radius:8px;padding:9px 13px;background:#fff;color:var(--ink);cursor:pointer}.search-row button:hover,.filter-chip:hover{background:#eff6ff;border-color:#93c5fd}
.filter-chips{display:flex;gap:8px;overflow-x:auto;padding:10px 0 2px;scrollbar-width:thin}.filter-chip{white-space:nowrap;font-size:13px;padding:6px 11px}.filter-chip[aria-pressed="true"]{background:#eaf3ff;border-color:#93c5fd;color:#124e84;font-weight:600}
.result-count{font-size:13px;color:var(--muted);margin:7px 0 0}.tool-group{scroll-margin-top:145px}.tool-table th:first-child{width:22%}.tool-table th:last-child{width:90px}.tool-name{font-weight:650}.tool-table tbody tr:hover td{background:#fafcff}
.empty-state{display:none;padding:22px;text-align:center;color:var(--muted);border:1px dashed var(--line);border-radius:8px}
@media (max-width:640px){.wrap{padding-left:15px;padding-right:15px}header{padding:20px 0;margin-bottom:16px}header .wrap{align-items:flex-start}h1{font-size:22px}.cards{grid-template-columns:repeat(2,minmax(0,1fr));gap:9px}.card{padding:12px}.card .num{font-size:24px}table{display:block;overflow-x:auto;white-space:normal}th,td{padding:7px 9px;font-size:13px;min-width:90px}.tool-table th:first-child{min-width:125px}.tool-table td:nth-child(2){min-width:240px}.tool-table td:last-child{min-width:70px}.search-row button{padding:9px}.directory-tools{margin:0 -15px;padding:10px 15px}.tool-group{scroll-margin-top:155px}.badge{margin-left:0;margin-top:5px}}
'@
Set-Content -Path (Join-Path $docs 'site.css') -Value $css -Encoding utf8
Set-Content -Path (Join-Path $docs '.nojekyll') -Value '' -Encoding ascii

# ── 首页
$sb = New-Object System.Text.StringBuilder
function AddLine($s){ [void]$sb.AppendLine($s) }
AddLine '<!doctype html>'
AddLine '<html lang="zh-CN"><head><meta charset="utf-8">'
AddLine '<meta name="viewport" content="width=device-width,initial-scale=1">'
AddLine '<meta name="theme-color" content="#f8fafc">'
AddLine "<title>周刊工具统计 · ruanyf/weekly</title>"
$cssVersion = [datetimeoffset]::Now.ToUnixTimeSeconds()
AddLine "<link rel=`"stylesheet`" href=`"site.css?v=$cssVersion`">"
AddLine '<link rel="alternate" type="application/rss+xml" title="周刊工具统计 RSS" href="feed.xml">'
AddLine '</head><body>'
AddLine '<a class="skip-link" href="#directory">跳转到工具目录</a>'
AddLine '<header><div class="wrap"><div>'
AddLine '<h1>《ruanyf/weekly》周刊工具统计</h1>'
AddLine '<div class="sub">从科技爱好者周刊 Issue 评论中识别、分类并持续跟踪的工具项目</div>'
AddLine '</div><div><a href="feed.xml">RSS 订阅</a> · <a href="https://github.com/ruanyf/weekly">ruanyf/weekly</a></div>'
AddLine '</div></header><div class="wrap">'

# 概览卡片
AddLine '<div class="cards">'
AddLine "<div class='card'><div class='num'>$($catRows.Count)</div><div class='lab'>目录收录项目（含待核验）</div></div>"
AddLine "<div class='card'><div class='num'>$($catGroups.Count)</div><div class='lab'>分类数</div></div>"
AddLine "<div class='card'><div class='num'>$($items.Count)</div><div class='lab'>RSS 评论快照</div></div>"
if ($latest) {
  $lc = if ($latest.Summary -match '(\d+) 条；工具项目及待核验线索：(\d+) 项') { "$($Matches[1]) / $($Matches[2])" } else { $latest.Summary }
  AddLine "<div class='card'><div class='num'>$lc</div><div class='lab'>最新一期 评论 / 线索</div></div>"
}
AddLine '</div>'

# 最新一期概览
if ($latest) {
  $ld = [string]$latest.Date
  $lt = [string]$latest.Title
  $lsum = [string]$latest.Summary
  $lg = $latest.Generated.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
  $llink = "weekly/$($latest.Name).html"
  AddLine '<h2>最新一期</h2>'
  AddLine "<p><a href='$llink'>${ld} · $lt</a></p>"
  if ($lsum) { AddLine "<p>$lsum</p>" }
  AddLine "<p class='muted'>生成时间：$lg Asia/Shanghai（北京时间 UTC+8）</p>"
}

# 分类统计
AddLine '<h2>分类统计</h2>'
AddLine '<table class="category-table"><thead><tr><th>分类</th><th>项目数</th></tr></thead><tbody>'
$groupIndex = 0
foreach ($g in $catGroups) { AddLine "<tr><td><a href='#category-$groupIndex'>$(& $esc $g.Name)</a></td><td>$($g.Count)</td></tr>"; $groupIndex++ }
AddLine '</tbody></table>'

# 最近周报列表
if ($dailyMeta.Count) {
  AddLine '<h2>往期周报</h2>'
  AddLine '<ul class="report-list">'
  foreach ($m in $dailyMeta) {
    $href = "weekly/$($m.Name).html"
    $meta = if ($m.Summary) { " — $($m.Summary)" } else { '' }
    AddLine "<li><a href='$href'><span class='date'>$($m.Date)</span></a><span class='badge'>$($m.Title)</span><div class='sub'>$meta</div></li>"
  }
  AddLine '</ul>'
}

# 年度工具目录
AddLine '<h2>年度工具目录（人工整理）</h2>'
AddLine '<p class="muted">人工整理的项目目录，按分类分组；目录含有待核验条目，介绍与类别以对应 Issue 正文为准。</p>'
$categoryNames = @('全部') + @($catGroups | ForEach-Object { $_.Name })
AddLine '<div class="directory-tools" role="search"><div class="search-row">'
AddLine '<input id="tool-search" type="search" placeholder="搜索工具、介绍或 Issue 号…" aria-label="搜索工具目录" autocomplete="off">'
AddLine '<button id="clear-search" type="button">清除</button></div><div class="filter-chips" aria-label="按分类筛选">'
$groupIndex = 0
foreach ($name in $categoryNames) {
  $label = if ($name -eq '全部') { '全部分类' } else { $name }
  $filter = if ($name -eq '全部') { '*' } else { "cat-$groupIndex" }
  $pressed = if ($name -eq '全部') { 'true' } else { 'false' }
  AddLine "<button class='filter-chip' type='button' data-filter='$filter' aria-pressed='$pressed'>$(& $esc $label)</button>"
  if ($name -ne '全部') { $groupIndex++ }
}
AddLine '</div><p class="result-count" id="result-count" aria-live="polite">显示全部工具</p></div>'
$groupIndex = 0
foreach ($g in $catGroups) {
  AddLine "<section class='tool-group' id='category-$groupIndex' data-category='cat-$groupIndex'><h3>$(& $esc $g.Name)（$($g.Count)）</h3>"
  AddLine '<table class="tool-table"><thead><tr><th>工具</th><th>介绍</th><th>Issue</th></tr></thead><tbody>'
  foreach ($r in ($g.Group | Sort-Object Name)) {
    $searchText = [System.Net.WebUtility]::HtmlEncode("$($r.Name) $($r.Intro) $($g.Name) $($r.Issue)")
    AddLine "<tr data-search='$searchText'><td class='tool-name'>$(& $esc $r.Name)</td><td>$(& $esc $r.Intro)</td><td><a href='$($r.Issue)'>#$($r.Issue -replace '.*/','')</a></td></tr>"
  }
  AddLine "</tbody></table></section>"
  $groupIndex++
}
AddLine '<p class="empty-state" id="empty-state">没有匹配的工具，试试其他关键词或分类。</p>'
AddLine '<script>(function(){const input=document.getElementById("tool-search"),clear=document.getElementById("clear-search"),count=document.getElementById("result-count"),empty=document.getElementById("empty-state"),groups=[...document.querySelectorAll(".tool-group")],rows=groups.flatMap(g=>[...g.querySelectorAll("tbody tr")]),chips=[...document.querySelectorAll(".filter-chip")];let category="*";function update(){const q=input.value.trim().toLocaleLowerCase();let shown=0;for(const group of groups){let inCategory=category==="*"||group.dataset.category===category;let n=0;for(const row of group.querySelectorAll("tbody tr")){const match=inCategory&&(!q||row.dataset.search.toLocaleLowerCase().includes(q));row.hidden=!match;if(match)n++}group.hidden=n===0;shown+=n}count.textContent=q||category!=="*"?`显示 ${shown} / ${rows.length} 个工具`: `显示全部 ${rows.length} 个工具`;empty.style.display=shown?"none":"block"}input.addEventListener("input",update);clear.addEventListener("click",()=>{input.value="";category="*";chips.forEach(c=>c.setAttribute("aria-pressed",c.dataset.filter==="*"?"true":"false"));update();input.focus()});chips.forEach(c=>c.addEventListener("click",()=>{category=c.dataset.filter;chips.forEach(x=>x.setAttribute("aria-pressed",x===c?"true":"false"));update()}));update()})();</script>'

# 数据口径
AddLine '<h2>数据口径</h2>'
AddLine '<ul>'
AddLine "<li>数据源：<code>http://127.0.0.1:1200/github/comments/ruanyf/weekly</code>（本地 RSSHub 实例），每次抓取增量评论。</li>"
AddLine "<li>RSS 评论快照：$($items.Count) 条，覆盖 $snapMin 至 $snapMax（北京时间 UTC+8）。</li>"
AddLine "<li>$rateNote</li>"
AddLine '<li>RSS 只返回最近 100 条评论；评论数 ≠ 新增工具数，待核验线索 ≠ 全部新增投稿。</li>'
AddLine '<li>投稿时间取 Issue 创建时间（非软件首发时间）；重复自荐合并；招聘、勘误、撤回项与跨年旧帖排除。</li>'
AddLine '<li>站点为纯静态，由本地 <code>scripts/gen-site.ps1</code> 从 <code>data/</code> 快照生成后推送，经 GitHub Pages 发布。</li>'
AddLine '</ul>'

AddLine "<footer>生成时间：$([datetimeoffset]::Now.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')) Asia/Shanghai · 数据与口径见 <a href='https://github.com/GFigting/weekly-tool-stats'>仓库</a></footer>"
AddLine '</div></body></html>'
$sb.ToString() | Set-Content -Path (Join-Path $docs 'index.html') -Encoding utf8

# ── RSS feed（每期周报一个条目）
$x = New-Object System.Text.StringBuilder
function AddXml($s){ [void]$x.AppendLine($s) }
AddXml '<?xml version="1.0" encoding="UTF-8"?>'
AddXml '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">'
AddXml '<channel>'
AddXml "<title>周刊工具统计 · ruanyf/weekly</title>"
AddXml "<link>$BaseUrl</link>"
AddXml '<description>科技爱好者周刊 Issue 评论中的工具项目统计与分类（RSS 快照）</description>'
AddXml '<language>zh-CN</language>'
AddXml "<atom:link href=`"${BaseUrl}feed.xml`" rel=`"self`" type=`"application/rss+xml`"/>"
if ($dailyMeta.Count) { AddXml "<lastBuildDate>$(& $rfc822 $dailyMeta[0].Generated)</lastBuildDate>" }
foreach ($m in $dailyMeta) {
  $link = "${BaseUrl}weekly/$($m.Name).html"
  AddXml '<item>'
  AddXml "<title>$(& $esc $m.Title)</title>"
  AddXml "<link>$link</link>"
  AddXml "<guid isPermaLink=`"false`">${BaseUrl}weekly/$($m.Name).html</guid>"
  AddXml "<pubDate>$(& $rfc822 $m.Generated)</pubDate>"
  AddXml "<description>$(& $esc $m.Summary)</description>"
  AddXml '</item>'
}
AddXml '</channel>'
AddXml '</rss>'
$x.ToString() | Set-Content -Path (Join-Path $docs 'feed.xml') -Encoding utf8

Write-Output ("SITE={0} BASE={1} WEEKLY={2} CATALOG={3}" -f $docs, $BaseUrl, $dailyMeta.Count, $catRows.Count)
