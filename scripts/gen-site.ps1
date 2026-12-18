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
$sync    = Get-Content -Raw (Join-Path $data 'run-log.json') -Encoding utf8 | ConvertFrom-Json

# ── 收集历史每日周报（排除年度报告与测试文件）
$daily = @(Get-ChildItem -Path $reports -Filter '*-tools.html' -File |
  Where-Object { $_.BaseName -match '^\d{4}-\d{2}-\d{2}-tools$' } |
  Sort-Object Name -Descending)

$dailyMeta = foreach ($f in $daily) {
  $html = Get-Content -Raw $f.FullName -Encoding utf8
  $title = if ($html -match '<h1>([^<]+)</h1>') { $Matches[1].Trim() } else { $f.BaseName }
  $summary = ''
  if ($html -match '<li>本周 RSS 评论：([^<]+)') { $summary = $Matches[1].Trim() }
  $classificationSummary = ''
  if ($html -match '<li>(已知工具（已分类）：[^<]+)</li>') { $classificationSummary = [System.Net.WebUtility]::HtmlDecode($Matches[1]) }
  $syncSummary = ''
  if ($html -match '<li>(同步窗口：[^<]+)</li>') { $syncSummary = [System.Net.WebUtility]::HtmlDecode($Matches[1]) }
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
  [pscustomobject]@{ File=$f; Name=$f.BaseName; Date=$f.BaseName.Substring(0,10); Title=$title; Summary=$summary; ClassificationSummary=$classificationSummary; SyncSummary=$syncSummary; Html=$html; Generated=$generated }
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
$syncNote = if ($sync.windowFromUtc -and $sync.windowToUtc) {
  $from = ([datetimeoffset]$sync.windowFromUtc).ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
  $to = ([datetimeoffset]$sync.windowToUtc).ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')
  "最近同步窗口：$from 至 $to（北京时间）；新增 $($sync.fetchedCount) 条。"
} else { '最近同步窗口尚未记录。' }
if ($sync.coverageGap) { $syncNote += ' RSS 最新 100 条未覆盖完整检查点。' }

# ── 样式表
$css = @'
:root{--ink:#182536;--muted:#647386;--line:#dce4eb;--accent:#126b70;--accent-dark:#0b5055;--bg:#f2f6f6;--paper:#fff;--hero:#122438;--lime:#d6ef82}
*{box-sizing:border-box}
html{scroll-behavior:smooth;scroll-padding-top:130px}
body{font:16px/1.65 system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif;margin:0;color:var(--ink);background:#f7f8f6}
.wrap{max-width:1160px;margin:0 auto;padding:0 24px 64px}
header{background:var(--hero);color:#f3f7fa;border-bottom:3px solid var(--lime);padding:32px 0 30px;margin-bottom:25px}
header .wrap{display:flex;flex-wrap:wrap;align-items:center;gap:16px;justify-content:space-between;padding-bottom:0}
h1{font-size:30px;margin:0;line-height:1.2;letter-spacing:.015em}
h2{font-size:21px;margin:34px 0 12px;padding-bottom:8px;border-bottom:1px solid var(--line);letter-spacing:.01em}
h3{font-size:17px;margin:18px 0 8px;color:#24374b}
a{color:var(--accent);text-decoration:none;overflow-wrap:anywhere}
a:hover{text-decoration:underline}
.sub{color:var(--muted);font-size:14px}.hero-sub{color:#c0cbd5;margin-top:8px}.hero-links{display:flex;gap:10px;align-items:center}.hero-links a{color:#eef5f7;border:1px solid #425466;border-radius:999px;padding:7px 13px;font-size:13px}.hero-links a:first-child{background:var(--lime);border-color:var(--lime);color:#233221;font-weight:700}.hero-links a:hover{text-decoration:none;filter:brightness(1.04)}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:14px;margin:18px 0}
.card{background:var(--paper);border:1px solid var(--line);border-radius:12px;padding:15px 18px;box-shadow:0 2px 8px rgba(20,43,61,.035)}
.card .num{font-size:28px;font-weight:750;color:var(--accent-dark);letter-spacing:-.03em}
.card .lab{color:var(--muted);font-size:13px}
.latest-card{display:flex;align-items:center;justify-content:space-between;gap:18px;padding:15px 18px;background:#edf4ef;border:1px solid #d4e4d9;border-radius:11px}.latest-card strong{display:block;font-size:16px}.latest-card .latest-meta{color:var(--muted);font-size:13px}.latest-card .latest-action{flex:none;background:var(--accent-dark);color:#fff;padding:8px 13px;border-radius:8px;font-size:13px;font-weight:650}.latest-card .latest-action:hover{text-decoration:none;background:#083f43}
table{border-collapse:collapse;width:100%;margin:10px 0}
th,td{border:1px solid var(--line);padding:9px 12px;text-align:left;vertical-align:top;font-size:14px}
th{background:#edf2f3;color:#34485b;font-weight:650}
.muted{color:var(--muted)}
.pill{white-space:nowrap}
ul.report-list{list-style:none;padding:0;margin:0}
ul.report-list li{background:var(--paper);border:1px solid var(--line);border-radius:10px;padding:12px 16px;margin-bottom:9px;transition:transform .16s ease,border-color .16s ease}
ul.report-list li:hover{transform:translateY(-1px);border-color:#b4c6cf}
ul.report-list li .date{font-weight:600}
footer{margin-top:44px;padding-top:16px;border-top:1px solid var(--line);color:var(--muted);font-size:13px}
.badge{display:inline-block;background:#eef2ff;color:#3730a3;border-radius:999px;padding:2px 10px;font-size:12px;margin-left:8px}
.skip-link{position:absolute;left:-9999px;top:auto}.skip-link:focus{left:12px;top:12px;z-index:20;background:#fff;padding:10px;border:2px solid var(--accent)}
.category-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(185px,1fr));gap:9px;margin:12px 0 22px}.category-link{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:10px 12px;background:var(--paper);border:1px solid var(--line);border-radius:9px;color:var(--ink);font-size:14px;transition:border-color .15s ease,background .15s ease}.category-link:hover{background:#eef5f2;border-color:#a8c3be;text-decoration:none}.category-count{font-size:12px;font-weight:700;color:var(--accent-dark);background:#e8f2ee;border-radius:999px;padding:2px 8px}
.directory-tools{position:sticky;top:0;z-index:5;background:rgba(247,248,246,.97);backdrop-filter:blur(10px);padding:12px 0;border-bottom:1px solid var(--line)}
.search-row{display:flex;gap:10px;align-items:center}.search-row input{flex:1;min-width:0;font:inherit;padding:11px 14px;border:1px solid #b9c8ce;border-radius:9px;background:#fff}.search-row input:focus{outline:3px solid #cde5de;border-color:var(--accent)}
.search-row button,.filter-chip{font:inherit;border:1px solid #c5d0d4;border-radius:9px;padding:9px 13px;background:#fff;color:var(--ink);cursor:pointer;transition:background .15s ease,border-color .15s ease,transform .15s ease}.search-row button:hover,.filter-chip:hover{background:#edf5f2;border-color:#9bbab3}.search-row button:active,.filter-chip:active{transform:translateY(1px)}.search-row button:disabled{opacity:.45;cursor:default}.search-meta{display:flex;justify-content:space-between;align-items:center;gap:12px}.shortcut-hint{font-size:12px;color:#718092}.shortcut-hint kbd{font:inherit;font-size:11px;padding:2px 5px;border:1px solid #cbd5dc;border-radius:4px;background:#fff;color:#485a68}
.filter-chips{display:flex;gap:8px;overflow-x:auto;padding:10px 0 2px;scrollbar-width:thin}.filter-chip{white-space:nowrap;font-size:13px;padding:6px 11px}.filter-chip[aria-pressed="true"]{background:var(--accent-dark);border-color:var(--accent-dark);color:#fff;font-weight:650}
.result-count{font-size:13px;color:var(--muted);margin:7px 0 0}.tool-group{scroll-margin-top:145px}.tool-table{background:#fff;border-radius:10px;overflow:hidden}.tool-table th:first-child{width:22%}.tool-table th:last-child{width:90px}.tool-name{font-weight:650;color:#172b3c}.tool-table tbody tr:hover td{background:#f2f7f5}
.tool-table a{font-weight:650}.tool-table a:focus-visible,.category-link:focus-visible,.filter-chip:focus-visible,.hero-links a:focus-visible{outline:3px solid #a8d8c8;outline-offset:2px}
.empty-state{display:none;padding:22px;text-align:center;color:var(--muted);border:1px dashed #b9c8ce;border-radius:10px;background:#fff}
@media (prefers-reduced-motion:reduce){html{scroll-behavior:auto}*,*::before,*::after{transition-duration:.01ms!important;animation-duration:.01ms!important}}
@media (max-width:640px){.wrap{padding-left:16px;padding-right:16px}header{padding:22px 0 20px;margin-bottom:16px}header .wrap{align-items:flex-start}h1{font-size:23px}.hero-links{width:100%}.cards{grid-template-columns:repeat(2,minmax(0,1fr));gap:9px}.card{padding:12px}.card .num{font-size:24px}.category-grid{grid-template-columns:repeat(2,minmax(0,1fr));gap:7px}.category-link{padding:8px 9px;font-size:12px}.latest-card{align-items:flex-start;flex-direction:column;gap:10px}.latest-action{align-self:flex-start}table{display:block;overflow-x:auto;white-space:normal}th,td{padding:7px 9px;font-size:13px;min-width:90px}.tool-table th:first-child{min-width:125px}.tool-table td:nth-child(2){min-width:240px}.tool-table td:last-child{min-width:70px}.search-row button{padding:9px}.directory-tools{margin:0 -16px;padding:10px 16px}.tool-group{scroll-margin-top:155px}.badge{margin-left:0;margin-top:5px}.shortcut-hint{font-size:11px}}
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
AddLine '</div><nav class="hero-links" aria-label="快捷入口"><a href="#directory">浏览工具</a><a href="feed.xml">RSS 订阅</a><a href="https://github.com/ruanyf/weekly">周刊源</a></nav>'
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
  AddLine '<section class="latest-card" aria-label="最新周报">'
  AddLine "<div><strong>最新一期：<span class='muted'>$ld</span></strong><div class='latest-meta'>$lsum · 更新于 $lg（北京时间）</div></div>"
  AddLine "<a class='latest-action' href='$llink'>查看周报 →</a></section>"
}

# 分类统计
AddLine '<h2>分类统计</h2>'
AddLine '<nav class="category-grid" aria-label="工具分类">'
$groupIndex = 0
foreach ($g in $catGroups) { AddLine "<a class='category-link' href='#category-$groupIndex'><span>$(& $esc $g.Name)</span><span class='category-count'>$($g.Count)</span></a>"; $groupIndex++ }
AddLine '</nav>'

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
AddLine '<h2 id="directory">年度工具目录</h2>'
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
AddLine '</div><div class="search-meta"><p class="result-count" id="result-count" aria-live="polite">显示全部工具</p><span class="shortcut-hint"><kbd>Ctrl</kbd>/<kbd>⌘</kbd> + <kbd>K</kbd> 搜索 · <kbd>Esc</kbd> 清除</span></div></div>'
$groupIndex = 0
foreach ($g in $catGroups) {
  AddLine "<section class='tool-group' id='category-$groupIndex' data-category='cat-$groupIndex'><h3>$(& $esc $g.Name)（$($g.Count)）</h3>"
  AddLine '<table class="tool-table"><thead><tr><th>工具</th><th>介绍</th><th>Issue</th></tr></thead><tbody>'
  foreach ($r in ($g.Group | Sort-Object Name)) {
    $searchText = [System.Net.WebUtility]::HtmlEncode("$($r.Name) $($r.Intro) $($g.Name) $($r.Issue)")
    AddLine "<tr data-search=`"$searchText`"><td class='tool-name'>$(& $esc $r.Name)</td><td>$(& $esc $r.Intro)</td><td><a href='$($r.Issue)'>#$($r.Issue -replace '.*/','')</a></td></tr>"
  }
  AddLine "</tbody></table></section>"
  $groupIndex++
}
AddLine '<p class="empty-state" id="empty-state">没有匹配的工具，试试其他关键词或分类。</p>'
AddLine '<script>(function(){const input=document.getElementById("tool-search"),clear=document.getElementById("clear-search"),count=document.getElementById("result-count"),empty=document.getElementById("empty-state"),groups=[...document.querySelectorAll(".tool-group")],rows=groups.flatMap(g=>[...g.querySelectorAll("tbody tr")]),chips=[...document.querySelectorAll(".filter-chip")];let category="*";function update(){const q=input.value.trim().toLocaleLowerCase();let shown=0;for(const group of groups){let inCategory=category==="*"||group.dataset.category===category;let n=0;for(const row of group.querySelectorAll("tbody tr")){const match=inCategory&&(!q||row.dataset.search.toLocaleLowerCase().includes(q));row.hidden=!match;if(match)n++}group.hidden=n===0;shown+=n}count.textContent=q||category!=="*"?`显示 ${shown} / ${rows.length} 个工具`:`显示全部 ${rows.length} 个工具`;clear.disabled=!q&&category==="*";empty.style.display=shown?"none":"block"}function reset(){input.value="";category="*";chips.forEach(c=>c.setAttribute("aria-pressed",c.dataset.filter==="*"?"true":"false"));update()}input.addEventListener("input",update);clear.addEventListener("click",()=>{reset();input.focus()});document.addEventListener("keydown",e=>{if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==="k"){e.preventDefault();input.focus()}if(e.key==="Escape"&&document.activeElement===input){reset()}});chips.forEach(c=>c.addEventListener("click",()=>{category=c.dataset.filter;chips.forEach(x=>x.setAttribute("aria-pressed",x===c?"true":"false"));update()}));update()})();</script>'

# 数据口径
AddLine '<h2>数据口径</h2>'
AddLine '<ul>'
AddLine "<li>数据源：<code>http://127.0.0.1:1200/github/comments/ruanyf/weekly</code>（本地 RSSHub 实例），每次抓取增量评论。</li>"
AddLine "<li>RSS 评论快照：$($items.Count) 条，覆盖 $snapMin 至 $snapMax（北京时间 UTC+8）。</li>"
AddLine "<li>$syncNote</li>"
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
AddXml '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">'
AddXml '<channel>'
AddXml "<title>周刊工具统计 · ruanyf/weekly</title>"
AddXml "<link>$BaseUrl</link>"
AddXml '<description>ruanyf/weekly 工具项目评论统计与待核验线索。每期提供统计口径、分类汇总、项目链接及完整 HTML 周报正文。</description>'
AddXml '<language>zh-CN</language>'
AddXml "<atom:link href=`"${BaseUrl}feed.xml`" rel=`"self`" type=`"application/rss+xml`"/>"
AddXml '<generator>weekly-tool-stats</generator>'
AddXml '<ttl>1440</ttl>'
if ($dailyMeta.Count) { AddXml "<lastBuildDate>$(& $rfc822 $dailyMeta[0].Generated)</lastBuildDate>" }
foreach ($m in $dailyMeta) {
  $link = "${BaseUrl}weekly/$($m.Name).html"
  $descriptionParts = @($m.Summary, $m.ClassificationSummary, $m.SyncSummary) | Where-Object { $_ }
  $description = $descriptionParts -join ' '
  # RSS content:encoded carries the full self-contained report. Split the rare
  # CDATA terminator safely so user-submitted text cannot close the XML section.
  $contentHtml = [string]$m.Html
  $contentHtml = $contentHtml.Replace(']]>', ']]]]><![CDATA[>')
  AddXml '<item>'
  AddXml "<title>$(& $esc $m.Title)</title>"
  AddXml "<link>$link</link>"
  AddXml "<guid isPermaLink=`"false`">${BaseUrl}weekly/$($m.Name).html</guid>"
  AddXml "<pubDate>$(& $rfc822 $m.Generated)</pubDate>"
  AddXml "<description>$(& $esc $description)</description>"
  AddXml '<dc:language>zh-CN</dc:language>'
  AddXml '<content:encoded><![CDATA['
  AddXml $contentHtml
  AddXml ']]></content:encoded>'
  AddXml '</item>'
}
AddXml '</channel>'
AddXml '</rss>'
$x.ToString() | Set-Content -Path (Join-Path $docs 'feed.xml') -Encoding utf8

Write-Output ("SITE={0} BASE={1} WEEKLY={2} CATALOG={3}" -f $docs, $BaseUrl, $dailyMeta.Count, $catRows.Count)
