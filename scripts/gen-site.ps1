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
:root{--ink:#152337;--muted:#687789;--line:#d9e1e8;--accent:#d7fa70;--accent-ink:#1b2a23;--teal:#176b70;--paper:#fff;--canvas:#f3f5f3;--navy:#10243a;--soft:#e9efec}
*{box-sizing:border-box}
:root{color-scheme:light;scroll-behavior:smooth;scroll-padding-top:24px}
*{box-sizing:border-box}body{margin:0;background:var(--canvas);color:var(--ink);font:15px/1.6 system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif}a{color:inherit;text-decoration:none}button,input,select{font:inherit}button{color:inherit}
.wrap{width:min(1320px,100% - 48px);margin:0 auto}.topbar{background:var(--navy);color:#f3f6f8;border-bottom:4px solid var(--accent)}header{background:var(--navy);color:#f3f6f8;border-bottom:4px solid var(--accent)}.topbar-inner{min-height:72px;display:flex;align-items:center;justify-content:space-between;gap:24px}.brand{font-weight:800;letter-spacing:.01em;font-size:19px}.brand small{display:block;color:#aab8c5;font-size:11px;font-weight:500;letter-spacing:.12em}.main-nav{display:flex;align-items:center;gap:8px}.main-nav a{color:#dbe4ea;padding:8px 12px;border-radius:999px;font-size:13px}.main-nav a:hover{background:#243d55;color:#fff}.main-nav .nav-feed{background:var(--accent);color:var(--accent-ink);font-weight:750}
.hero{padding:42px 0 30px;display:grid;grid-template-columns:1fr auto;align-items:end;gap:28px}.eyebrow{font-size:11px;letter-spacing:.16em;text-transform:uppercase;color:var(--teal);font-weight:800}.hero h1{font-size:clamp(34px,5vw,58px);line-height:1.04;letter-spacing:-.045em;margin:12px 0 12px;max-width:760px}.hero-copy{font-size:16px;color:var(--muted);max-width:640px;margin:0}.hero-stat{border-left:1px solid #cbd5d4;padding:4px 0 4px 26px;min-width:185px}.hero-stat strong{font-size:38px;line-height:1;color:var(--teal);display:block;letter-spacing:-.05em}.hero-stat span{font-size:12px;color:var(--muted)}
.latest-strip{display:flex;align-items:center;justify-content:space-between;gap:18px;background:#e5ece7;border:1px solid #d5dfd9;padding:14px 18px;border-radius:12px;margin:0 0 34px}.latest-label{font-size:10px;text-transform:uppercase;letter-spacing:.12em;color:#627466;font-weight:800}.latest-strip strong{font-size:16px}.latest-strip .latest-meta{color:var(--muted);font-size:12px}.latest-action{background:var(--navy);color:#fff;padding:8px 13px;border-radius:7px;font-size:12px;font-weight:700;white-space:nowrap}.latest-action:hover{background:var(--teal);text-decoration:none}
.discovery-head{display:flex;justify-content:space-between;align-items:end;gap:20px;margin-bottom:17px}.discovery-head h2{font-size:28px;line-height:1.1;margin:0;letter-spacing:-.03em}.discovery-head p{color:var(--muted);margin:7px 0 0;font-size:13px}.freshness{font-size:11px;color:var(--muted);text-align:right}.search-box{display:flex;align-items:center;gap:12px;background:#fff;border:1px solid #cbd6d5;border-radius:12px;padding:5px 7px 5px 17px;box-shadow:0 7px 24px rgba(20,40,56,.06);margin-bottom:17px}.search-icon{font-size:21px;color:#768b8e}.search-box input{flex:1;min-width:0;border:0;outline:0;background:transparent;padding:11px 0;font-size:16px}.search-box input::placeholder{color:#9aa6ad}.search-box:focus-within{outline:3px solid #c7e2db;border-color:var(--teal)}.search-box button{border:0;border-radius:8px;background:#eef2ef;padding:8px 12px;cursor:pointer;font-size:12px}.search-box button:disabled{opacity:.45;cursor:default}.key-hint{font-size:10px;color:#829097;white-space:nowrap;padding-right:8px}.key-hint kbd{border:1px solid #d9dfdf;background:#f7f8f6;border-radius:4px;padding:2px 4px;font:inherit;color:#596970}
.discovery-layout{display:grid;grid-template-columns:210px minmax(0,1fr);gap:22px;align-items:start}.category-rail{position:sticky;top:18px;padding:10px;background:#e8eeeb;border:1px solid #d9e1dd;border-radius:12px}.rail-title{font-size:10px;text-transform:uppercase;letter-spacing:.13em;color:#74817d;font-weight:800;padding:5px 9px 9px}.category-option{display:flex;width:100%;justify-content:space-between;align-items:center;gap:8px;border:0;background:transparent;text-align:left;border-radius:8px;padding:9px 10px;font-size:12px;cursor:pointer}.category-option:hover{background:#f8faf8}.category-option[aria-pressed="true"]{background:var(--navy);color:#fff;font-weight:700}.category-option .count{color:#73817d;font-size:11px}.category-option[aria-pressed="true"] .count{color:var(--accent)}
.results-toolbar{display:flex;justify-content:space-between;align-items:center;gap:12px;margin:0 0 12px}.result-count{font-size:12px;color:var(--muted)}.view-controls{display:flex;gap:8px;align-items:center}.view-controls select{border:1px solid var(--line);background:#fff;border-radius:7px;padding:7px 9px;font-size:12px;color:#41515f}.view-toggle{border:1px solid var(--line);background:#fff;border-radius:7px;padding:6px 9px;cursor:pointer;color:#5f6f79;font-size:12px}.view-toggle[aria-pressed="true"]{background:var(--navy);color:#fff;border-color:var(--navy)}
.tool-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}.tool-card{display:flex;flex-direction:column;min-height:205px;background:#fff;border:1px solid var(--line);border-radius:12px;padding:15px 16px 13px;box-shadow:0 2px 9px rgba(20,39,56,.025);transition:transform .16s ease,border-color .16s ease,box-shadow .16s ease}.tool-card:hover{transform:translateY(-2px);border-color:#aabdb9;box-shadow:0 12px 24px rgba(20,39,56,.08)}.card-top{display:flex;align-items:center;justify-content:space-between;gap:8px}.tool-category{font-size:10px;letter-spacing:.02em;color:var(--teal);font-weight:750;background:#e8f1ed;padding:4px 7px;border-radius:5px}.issue-link{font-size:10px;color:#7c8994}.tool-card h3{font-size:17px;line-height:1.25;margin:13px 0 7px;letter-spacing:-.015em}.tool-card p{font-size:12px;line-height:1.55;color:#657383;margin:0 0 14px;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden}.card-footer{margin-top:auto;border-top:1px solid #edf0f1;padding-top:9px;display:flex;justify-content:space-between;align-items:center;gap:8px}.tool-date{font-size:10px;color:#89949d}.card-action{font-size:11px;font-weight:750;color:var(--teal)}.card-action:hover{text-decoration:underline}.tool-grid.list-view{grid-template-columns:1fr}.tool-grid.list-view .tool-card{min-height:0;display:grid;grid-template-columns:minmax(150px,.9fr) minmax(220px,2fr) auto;align-items:center;column-gap:16px;padding:12px 15px}.tool-grid.list-view .card-top{grid-column:1}.tool-grid.list-view .tool-card h3{grid-column:1;margin:6px 0 0}.tool-grid.list-view .tool-card p{grid-column:2;grid-row:1/3;margin:0;display:block}.tool-grid.list-view .card-footer{grid-column:3;grid-row:1/3;border:0;padding:0;display:flex;flex-direction:column;align-items:flex-end}.empty-state{display:none;text-align:center;padding:42px 20px;border:1px dashed #bbc9c7;border-radius:12px;color:var(--muted);background:#fff}
.support-sections{display:grid;grid-template-columns:1.1fr .9fr;gap:22px;margin:54px 0 0}.support-section h2{font-size:16px;margin:0 0 12px}.report-list{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px;padding:0;margin:0;list-style:none}.report-list li{background:#fff;border:1px solid var(--line);border-radius:9px;padding:10px 12px}.report-list li a{font-size:12px;font-weight:750}.report-list .sub{font-size:10px;margin-top:4px;line-height:1.4}.report-list .badge{display:none}.methodology{background:#fff;border:1px solid var(--line);border-radius:10px;padding:13px 15px}.methodology summary{cursor:pointer;font-weight:700;font-size:12px}.methodology ul{padding-left:18px;margin:10px 0 0;color:var(--muted);font-size:11px}.methodology li+li{margin-top:5px}footer{margin:36px 0 0;padding:18px 0 24px;border-top:1px solid var(--line);color:var(--muted);font-size:11px}
.skip-link{position:absolute;left:-9999px;top:auto}.skip-link:focus{left:12px;top:12px;z-index:20;background:#fff;padding:10px;border:2px solid var(--teal)}
button:focus-visible,a:focus-visible,select:focus-visible{outline:3px solid #a8d8c8;outline-offset:2px}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{scroll-behavior:auto!important;transition-duration:.01ms!important;animation-duration:.01ms!important}}
@media (max-width:1000px){.tool-grid{grid-template-columns:repeat(2,minmax(0,1fr))}.discovery-layout{grid-template-columns:185px minmax(0,1fr);gap:16px}.tool-grid.list-view .tool-card{grid-template-columns:minmax(120px,.9fr) minmax(180px,1.5fr) auto}.tool-grid.list-view .tool-card p{grid-column:2}}
@media (max-width:700px){.wrap{width:min(100% - 28px,520px)}.topbar-inner{min-height:60px;align-items:center}.brand{font-size:15px}.brand small{font-size:9px}.main-nav{gap:2px}.main-nav a{padding:7px 8px;font-size:11px}.main-nav a:nth-child(2){display:none}.hero{grid-template-columns:1fr;padding:30px 0 22px;gap:16px}.hero h1{font-size:38px}.hero-copy{font-size:14px}.hero-stat{border-left:0;border-top:1px solid #cbd5d4;padding:12px 0 0;display:flex;align-items:baseline;gap:10px}.hero-stat strong{font-size:28px}.latest-strip{margin-bottom:25px;padding:12px 13px}.latest-strip strong{font-size:14px}.latest-meta{font-size:10px!important}.latest-action{font-size:10px;padding:7px 9px}.discovery-head{align-items:flex-start}.discovery-head h2{font-size:24px}.freshness{font-size:9px;max-width:116px}.search-box{gap:8px;padding-left:11px}.search-box input{font-size:14px}.key-hint{display:none}.discovery-layout{grid-template-columns:1fr;gap:10px}.category-rail{position:static;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:3px;overflow:visible;white-space:normal;padding:7px}.rail-title{grid-column:1/-1}.category-option{width:100%;padding:7px 9px;font-size:10px}.category-option .count{margin-left:3px}.results-toolbar{align-items:center}.tool-grid{grid-template-columns:1fr;gap:9px}.tool-card{min-height:0;padding:13px 14px}.tool-card h3{margin-top:10px}.tool-grid.list-view .tool-card{display:flex;align-items:stretch}.tool-grid.list-view .card-top{order:0}.tool-grid.list-view .tool-card h3{order:1}.tool-grid.list-view .tool-card p{order:2;display:-webkit-box;margin-bottom:12px}.tool-grid.list-view .card-footer{order:3;flex-direction:row;align-items:center;border-top:1px solid #edf0f1;padding-top:9px}.support-sections{grid-template-columns:1fr;gap:26px;margin-top:38px}.report-list{grid-template-columns:1fr 1fr}.support-section h2{font-size:15px}}
@media (max-width:390px){.main-nav a{font-size:10px;padding:6px}.hero h1{font-size:34px}.view-controls select{max-width:116px}.report-list{grid-template-columns:1fr}}
'@
Set-Content -Path (Join-Path $docs 'site.css') -Value $css -Encoding utf8
Set-Content -Path (Join-Path $docs '.nojekyll') -Value '' -Encoding ascii

# ── 首页
$sb = New-Object System.Text.StringBuilder
function AddLine($s){ [void]$sb.AppendLine($s) }
AddLine '<!doctype html>'
AddLine '<html lang="zh-CN"><head><meta charset="utf-8">'
AddLine '<meta name="viewport" content="width=device-width,initial-scale=1">'
AddLine '<meta name="theme-color" content="#10243a">'
AddLine "<title>周刊工具统计 · ruanyf/weekly</title>"
$cssVersion = [datetimeoffset]::Now.ToUnixTimeSeconds()
AddLine "<link rel=`"stylesheet`" href=`"site.css?v=$cssVersion`">"
AddLine '<link rel="alternate" type="application/rss+xml" title="周刊工具统计 RSS" href="feed.xml">'
AddLine '</head><body>'
AddLine '<a class="skip-link" href="#directory">跳转到工具目录</a>'
AddLine '<header><div class="wrap topbar-inner"><a class="brand" href="./">周刊工具库<small>RUANYF WEEKLY · TOOLS</small></a><nav class="main-nav" aria-label="主导航"><a href="#directory">发现工具</a><a href="#reports">周报归档</a><a class="nav-feed" href="feed.xml">RSS 订阅</a></nav></div></header>'
AddLine '<main class="wrap">'

# 搜索优先的发现页 Hero
$latestDate = if ($latest) { [string]$latest.Date } else { '—' }
$syncDate = if ($sync.windowToUtc) { ([datetimeoffset]$sync.windowToUtc).ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '尚未同步' }
AddLine '<section class="hero"><div><div class="eyebrow">Technology tools, curated weekly</div><h1>发现值得一试的<br>工具与项目。</h1><p class="hero-copy">从《科技爱好者周刊》的项目自荐与评论中，整理工具线索、分类和上下文。先搜索，再决定要不要点开。</p></div>'
AddLine "<div class='hero-stat'><strong>$($catRows.Count)</strong><span>目录条目 · 最近更新 $syncDate（北京时间）</span></div></section>"

# 最新周报压缩为单行次级入口
if ($latest) {
  $latestSummary = [System.Net.WebUtility]::HtmlEncode([string]$latest.Summary)
  $latestLink = "weekly/$($latest.Name).html"
  AddLine "<section class='latest-strip' aria-label='最新周报'><div><div class='latest-label'>本周最新 · $latestDate</div><strong>$latestSummary</strong><div class='latest-meta'>目录收录 $($catRows.Count) 项 · RSS 快照 $($items.Count) 条</div></div><a class='latest-action' href='$latestLink'>打开完整周报 ↗</a></section>"
}

# 搜索、分类筛选、排序与卡片/列表视图
AddLine "<section id=`"directory`" aria-labelledby=`"directory-title`"><div class=`"discovery-head`"><div><h2 id=`"directory-title`">工具发现</h2><p>搜索名称、介绍或 Issue 编号；分类可组合浏览。</p></div><div class=`"freshness`">RSS 快照：$snapMin — $snapMax<br>UTC+8 · 评论快照，非全年全量</div></div>"
AddLine '<div class="search-box"><span class="search-icon" aria-hidden="true">⌕</span><input id="tool-search" type="search" placeholder="试试：本地知识库、截图、AI Agent…" aria-label="搜索工具、功能说明或 Issue 编号" autocomplete="off"><span class="key-hint"><kbd>Ctrl</kbd>/<kbd>⌘</kbd> <kbd>K</kbd></span><button id="clear-search" type="button" disabled>清除</button></div>'
AddLine '<div class="discovery-layout"><aside class="category-rail" aria-label="按分类筛选"><div class="rail-title">分类</div>'
$groupIndex = 0
AddLine "<button class='category-option' type='button' data-filter='*' aria-pressed='true'><span>全部工具</span><span class='count'>$($catRows.Count)</span></button>"
foreach ($g in $catGroups) { AddLine "<button class='category-option' type='button' data-filter='cat-$groupIndex' aria-pressed='false'><span>$(& $esc $g.Name)</span><span class='count'>$($g.Count)</span></button>"; $groupIndex++ }
AddLine '</aside><div class="result-main"><div class="results-toolbar"><span id="result-count" class="result-count" aria-live="polite">显示全部工具</span><div class="view-controls"><select id="sort-select" aria-label="排序方式"><option value="name">名称 A–Z</option><option value="category">按分类</option><option value="newest">投稿时间新→旧</option></select><button class="view-toggle" type="button" data-view="grid" aria-pressed="true" aria-label="卡片视图">卡片</button><button class="view-toggle" type="button" data-view="list" aria-pressed="false" aria-label="列表视图">列表</button></div></div><div id="tool-grid" class="tool-grid">'
$categoryLookup = @{}
$groupIndex = 0
foreach ($g in $catGroups) { $categoryLookup[$g.Name] = "cat-$groupIndex"; $groupIndex++ }
foreach ($r in $catRows) {
  $categoryId = $categoryLookup[$r.Category]
  $searchText = [System.Net.WebUtility]::HtmlEncode("$($r.Name) $($r.Intro) $($r.Category) $($r.Issue)")
  $nameAttr = [System.Net.WebUtility]::HtmlEncode([string]$r.Name)
  $dateAttr = [System.Net.WebUtility]::HtmlEncode([string]$r.Created)
  $issueNum = ($r.Issue -replace '.*/issues/','')
  $dateLabel = if ($r.Created) { "投稿 $($r.Created)" } else { '投稿时间待核验' }
  AddLine "<article class='tool-card' data-category='$categoryId' data-name=`"$nameAttr`" data-created='$dateAttr' data-search=`"$searchText`"><div class='card-top'><span class='tool-category'>$(& $esc $r.Category)</span><a class='issue-link' href='$($r.Issue)' aria-label='查看 Issue $issueNum'>ISSUE #$issueNum ↗</a></div><h3>$(& $esc $r.Name)</h3><p>$(& $esc $r.Intro)</p><div class='card-footer'><span class='tool-date'>$dateLabel</span><a class='card-action' href='$($r.Issue)'>查看项目线索 ↗</a></div></article>"
}
AddLine '</div><div class="empty-state" id="empty-state">没有匹配结果。清除筛选，或试试更短的关键词。</div></div></div></section>'

# 辅助信息：归档与数据口径下沉
AddLine '<div class="support-sections"><section id="reports" class="support-section"><h2>周报归档</h2><ul class="report-list">'
foreach ($m in ($dailyMeta | Select-Object -First 8)) {
  $href = "weekly/$($m.Name).html"
  $summary = [System.Net.WebUtility]::HtmlEncode([string]$m.Summary)
  AddLine "<li><a href='$href'>$($m.Date) 周报 ↗</a><div class='sub'>$summary</div></li>"
}
AddLine '</ul></section><section class="support-section"><h2>数据与口径</h2><details class="methodology"><summary>展开来源、同步状态和统计范围</summary><ul>'
AddLine '<li>数据源为本地 RSSHub 的 ruanyf/weekly Issue 评论 RSS。RSS 每次最多返回最近 100 条，报告为评论快照，不等于全年全量。</li>'
AddLine "<li>当前 RSS 快照 $($items.Count) 条，覆盖 $snapMin 至 $snapMax（北京时间 UTC+8）。</li>"
AddLine "<li>$syncNote</li><li>$rateNote</li>"
AddLine '<li>目录按人工整理归类，含待核验条目；投稿时间取 Issue 创建时间，非软件首发时间。重复 Issue 合并，招聘、勘误及撤回项排除。</li>'
AddLine '</ul></details></section></div>'
AddLine "<footer>《ruanyf/weekly》工具发现页 · 生成时间 $([datetimeoffset]::Now.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')) Asia/Shanghai · <a href='https://github.com/GFigting/weekly-tool-stats'>查看数据仓库 ↗</a></footer>"
AddLine '</main>'
AddLine '<script>(function(){const input=document.getElementById("tool-search"),clear=document.getElementById("clear-search"),count=document.getElementById("result-count"),empty=document.getElementById("empty-state"),grid=document.getElementById("tool-grid"),cards=[...grid.querySelectorAll(".tool-card")],filters=[...document.querySelectorAll(".category-option")],sort=document.getElementById("sort-select"),views=[...document.querySelectorAll(".view-toggle")];let category="*",view="grid";function render(){const q=input.value.trim().toLocaleLowerCase();const visible=[];for(const card of cards){const match=(category==="*"||card.dataset.category===category)&&(!q||card.dataset.search.toLocaleLowerCase().includes(q));card.hidden=!match;if(match)visible.push(card)}const mode=sort.value;visible.sort((a,b)=>mode==="category"?a.dataset.category.localeCompare(b.dataset.category)||a.dataset.name.localeCompare(b.dataset.name,"zh-CN"):mode==="newest"?(b.dataset.created||"").localeCompare(a.dataset.created||"")||a.dataset.name.localeCompare(b.dataset.name,"zh-CN"):a.dataset.name.localeCompare(b.dataset.name,"zh-CN"));visible.forEach(card=>grid.appendChild(card));grid.classList.toggle("list-view",view==="list");count.textContent=q||category!=="*"?`显示 ${visible.length} / ${cards.length} 个项目`:`共 ${cards.length} 个项目`;clear.disabled=!q&&category==="*";empty.style.display=visible.length?"none":"block"}function reset(){input.value="";category="*";filters.forEach(button=>button.setAttribute("aria-pressed",button.dataset.filter==="*"?"true":"false"));render()}input.addEventListener("input",render);sort.addEventListener("change",render);clear.addEventListener("click",()=>{reset();input.focus()});filters.forEach(button=>button.addEventListener("click",()=>{category=button.dataset.filter;filters.forEach(x=>x.setAttribute("aria-pressed",x===button?"true":"false"));render()}));views.forEach(button=>button.addEventListener("click",()=>{view=button.dataset.view;views.forEach(x=>x.setAttribute("aria-pressed",x===button?"true":"false"));render()}));document.addEventListener("keydown",event=>{if((event.ctrlKey||event.metaKey)&&event.key.toLowerCase()==="k"){event.preventDefault();input.focus()}if(event.key==="Escape"&&document.activeElement===input)reset()});render()})();</script>'
AddLine '</body></html>'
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
