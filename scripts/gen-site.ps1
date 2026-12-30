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

# 分类图标：与周报共用同一份内联 SVG 映射，避免站点有图标、报告没有。
. (Join-Path $PSScriptRoot 'icons.ps1')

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

# 从 Issue 正文提取源地址；正文仍按原文展示，链接以独立 chips 提供。
function Get-BodyLinks([string]$text) {
  $found = New-Object System.Collections.Generic.List[string]
  if (-not $text) { return ,$found }
  foreach ($m in [regex]::Matches($text, '(?<![\w.])https?://[^\s<>"\)\]\|]+')) {
    $url = Trim-UrlEnd $m.Value
    if ($url -and $url -notmatch 'github\.com/ruanyf/weekly/(issues|pull)') { $found.Add($url) }
  }
  $seen = @{}
  $unique = New-Object System.Collections.Generic.List[string]
  foreach ($url in $found) { if (-not $seen.ContainsKey($url)) { $seen[$url] = $true; $unique.Add($url) } }
  return ,$unique
}

# 剥离 URL 尾部的 HTML 实体残留（文本已转义时 &amp; 等会贴在 URL 尾部）。
function Strip-HtmlEntityTail([string]$u) {
  while ($u -match '&(amp|lt|gt|quot);$') { $u = $u.Substring(0, $u.Length - $Matches[0].Length) }
  return $u
}

. (Join-Path $PSScriptRoot 'post-content.ps1')
function Get-BodyLinks([string]$text) { return ,(Get-ExtractedLinks $text) }

# 当期报告结构化数据：period-report.ps1 产出 data/period-current.json，
# RSS 卡片直接消费，完整正文与全部源链接不再依赖 HTML 表格正则。
$script:PeriodData = $null
$periodDataPath = Join-Path $data 'period-current.json'
if (Test-Path $periodDataPath) {
  try { $script:PeriodData = Get-Content -Raw $periodDataPath -Encoding utf8 | ConvertFrom-Json } catch { $script:PeriodData = $null }
}

function Get-RssStatusClass([string]$status) {
  if ($status -like '已分类*') { return 'rt-st-manual' }
  if ($status -like '自动分类*') { return 'rt-st-auto' }
  return 'rt-st-pending'
}

# ── 从结构化 JSON 构建 RSS content：完整正文卡片 + 全部源项目外链。
function New-RssContentFromPeriodData($pd, [string]$baseUrl) {
  $esc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.AppendLine('<style>.rt{background:#fff;border:1px solid #dce4e9;border-radius:12px;padding:14px;margin:0 0 12px;overflow:hidden}.rt-top{display:flex;gap:7px;flex-wrap:wrap;align-items:center}.rt-cat{display:inline-flex;align-items:center;gap:4px;background:#e6f3f0;color:#0f7a72;font-size:11px;font-weight:750;border-radius:6px;padding:4px 8px}.rt-status{font-size:10px;border-radius:999px;padding:4px 9px;font-weight:650}.rt-st-manual{background:#e8f4e3;color:#2e6d33}.rt-st-auto{background:#fdf1e6;color:#a8551e}.rt-st-pending{background:#eef2f5;color:#5a6a78}.rt h3{font-size:17px;line-height:1.35;margin:11px 0 3px}.rt h3 a{color:#10243a}.rt-meta{font-size:11px;color:#68788a;margin:0 0 10px}.rt-meta a{font-weight:700}.rt-body{font-size:13px;line-height:1.72;color:#3d4e60;border-top:1px dashed #e2e8ec;padding-top:10px;overflow-wrap:anywhere;word-break:break-word}.rt-body a{color:#0f7a72}.rt-links{margin-top:11px}.rt-links-label{font-size:10px;color:#68788a;font-weight:750;display:block;margin-bottom:5px;letter-spacing:.04em}.rt-chiprow{display:flex;flex-wrap:wrap;gap:6px}.rt-link{display:inline-flex;align-items:center;background:#e6f3f0;border:1px solid #c8e2dc;color:#0f7a72;border-radius:8px;padding:5px 9px;font-size:11px;font-weight:650;text-decoration:none}.rt-link:hover{background:#d8eee9}.rt-ico{width:11px;height:11px;stroke:currentColor;stroke-width:2;fill:none;stroke-linecap:round;stroke-linejoin:round;vertical-align:-1px;margin-right:3px}.rt-section{font-size:16px;margin:20px 2px 10px;color:#10243a}.rt-pills{display:flex;flex-wrap:wrap;gap:6px;margin:0 0 14px}.rt-pill{display:inline-flex;align-items:center;gap:4px;background:#eef4f0;color:#0f7a72;border:1px solid #d3e3dc;border-radius:999px;padding:4px 10px;font-size:11px;font-weight:650}.rt-week{background:#f0f4f8;border:1px solid #d6e0e9;border-radius:10px;padding:11px 13px;font-size:12px;color:#3d5266;margin:18px 0 6px}.rt-note{background:#eef4f0;border-radius:9px;padding:10px 12px;margin:12px 0;font-size:12px;color:#42565c}</style>')
  [void]$sb.AppendLine("<div class=`"rt-note`"><b>同步窗口</b>：$(& $esc $pd.syncFrom) 至 $(& $esc $pd.syncTo)（北京时间，左开右闭）；本次新增自荐 Issue $($pd.counts.selfIntroPosts) 条（剔除 $($pd.excludedNonIntro) 条非自荐）。</div>")
  [void]$sb.AppendLine("<div class=`"rt-note`">$(& $esc $pd.refreshNote)</div>")
  $titleCount = @($pd.rows | Where-Object 分类依据 -eq '标题').Count
  $bodyCount = @($pd.rows | Where-Object 分类依据 -eq '正文兜底').Count
  [void]$sb.AppendLine("<div class=`"rt-note`">人工目录已分类 $($pd.counts.manual) 项；自动分类 $($pd.counts.auto) 项（标题 $titleCount，正文兜底 $bodyCount）；待人工复核 $($pd.counts.pending) 项。</div>")
  if ($pd.categories -and $pd.categories.Count -gt 0) {
    [void]$sb.AppendLine('<div class="rt-section">分类概览</div><div class="rt-pills">')
    foreach ($cat in $pd.categories) {
      [void]$sb.AppendLine("<span class=`"rt-pill`">$(New-CategoryIcon $cat.name 'rt-ico')$(& $esc $cat.name) · $($cat.count)</span>")
    }
    [void]$sb.AppendLine('</div>')
  }
  $rssRows = @($pd.rows)
  [void]$sb.AppendLine("<div class=`"rt-section`">自荐项目明细（$($rssRows.Count) 项 · 完整正文）</div>")
  foreach ($r in $rssRows) {
    $issueNum = ([string]$r.Issue -replace '.*/issues/','')
    $bodyHtml = New-BodyHtml ([string]$r.正文)
    $chips = ''
    if ($r.链接) {
      $chipList = foreach ($u in @($r.链接)) {
        $host_ = try { ([uri]$u).Host } catch { $u }
        $safeU = & $esc $u
        $safeHost = & $esc $host_
        "<a class=`"rt-link`" href=`"$safeU`" target=`"_blank`" rel=`"noopener`">↗ $safeHost</a>"
      }
      $chips = "<div class=`"rt-links`"><span class=`"rt-links-label`">源项目链接（$(@($r.链接).Count)）</span><div class=`"rt-chiprow`">$chipList</div></div>"
    }
    $stClass = Get-RssStatusClass ([string]$r.状态)
    [void]$sb.AppendLine("<article class=`"rt`"><div class=`"rt-top`"><span class=`"rt-cat`">$(New-CategoryIcon $r.分类 'rt-ico')$(& $esc $r.分类)</span><span class=`"rt-status $stClass`">$(& $esc $r.状态)</span></div><h3><a href=`"$(& $esc $r.Issue)`" target=`"_blank`" rel=`"noopener`">$(& $esc $r.Issue标题)</a></h3><div class=`"rt-meta`"><a href=`"$(& $esc $r.Issue)`" target=`"_blank`" rel=`"noopener`">Issue #$issueNum ↗</a> · 投稿 $(& $esc $r.投稿时间) · 最后评论 $(& $esc $r.本周最后评论) · 评论 $($r.评论数)</div><div class=`"rt-body`">$bodyHtml</div>$chips</article>")
  }
  [void]$sb.AppendLine("<div class=`"rt-week`"><b>本周累计</b>：自荐 Issue $($pd.week.posts) 条；项目与线索 $($pd.week.projects) 项；人工 $($pd.week.manual) / 自动 $($pd.week.auto) / 待复核 $($pd.week.pending)。</div>")
  [void]$sb.AppendLine("<div class=`"rt-note`">统计口径：只统计标题含「自荐」的工具 Issue，文章/资料/勘误/招聘剔除；人工目录优先，分类先标题，标题未命中或冲突再用正文兜底，标题明确时正文不覆盖。Issue 快照 $($pd.snapshotCount) 条，覆盖 $($pd.snapshotFrom) 至 $($pd.snapshotTo)。正文中的源项目 URL 已拆分为外链。生成时间：$(& $esc $pd.generated) Asia/Shanghai。</div>")
  [void]$sb.AppendLine("<p style=`"text-align:center;margin:14px 0`"><a class=`"rss-open`" href=`"${baseUrl}weekly/$($pd.stamp)-tools.html`">打开网页完整周报 ↗</a></p>")
  return $sb.ToString()
}

# ── RSS 正文专用移动优先模板：将周报表格转换为易读的项目卡片
function Convert-HtmlFragmentToText([string]$fragment) {
  $text = [regex]::Replace($fragment, '<br\s*/?>', ' ' , 'IgnoreCase')
  $text = [regex]::Replace($text, '<[^>]+>', ' ')
  $text = [System.Net.WebUtility]::HtmlDecode($text)
  return (($text -replace '\s+', ' ').Trim())
}

# Issue 正文常带 Markdown 标记；转纯文本时一并清理，避免 `**加粗**`、`### 标题` 露在卡片里。
function Clear-MarkdownNoise([string]$text) {
  if (-not $text) { return '' }
  $t = $text
  $t = [regex]::Replace($t, '!\[[^\]]*\]\([^)]*\)', ' ')          # 图片
  $t = [regex]::Replace($t, '\[([^\]]*)\]\([^)]*\)', '$1')          # 链接保留文字
  $t = [regex]::Replace($t, '#{1,6}\s+', '')                        # 标题井号（含换行被折叠后的行中情况）
  $t = [regex]::Replace($t, '\*\*|__|~~|`', '')                     # 强调与行内代码
  $t = [regex]::Replace($t, '(?:^|\s)[-*]\s+', ' ')                 # 列表符号（不处理 + 以免破坏 "A + B"）
  $t = [regex]::Replace($t, '(?m)^\s*>\s*', '')                     # 引用
  $t = [regex]::Replace($t, '(?m)^\s*\|?[\s:|-]{4,}\|?\s*$', ' ')   # 表格分隔线
  $t = [regex]::Replace($t, '\|', ' ')                              # 表格竖线
  return (($t -replace '\s+', ' ').Trim())
}

function New-RssMobileContent($meta, [string]$baseUrl) {
  # 当期报告有结构化数据时直接消费（完整正文 + 源链接卡片）；历史期报告继续表格解析。
  if ($script:PeriodData -and $meta.Name -eq "$($script:PeriodData.stamp)-tools") {
    return New-RssContentFromPeriodData $script:PeriodData $baseUrl
  }
  $html = [string]$meta.Html
  $esc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
  $zone = [TimeSpan]::FromHours(8)
  $reportUrl = "${baseUrl}weekly/$($meta.Name).html"
  $weekRange = ''
  if ($html -match '本周区间：([^<]+)') { $weekRange = [System.Net.WebUtility]::HtmlDecode($Matches[1]).Trim() }

  $stats = New-Object System.Collections.Generic.List[object]
  $summaryMatch = [regex]::Match([string]$meta.Summary, '(\d+)\s*条.*?线索：\s*(\d+)\s*项')
  if ($summaryMatch.Success) {
    $stats.Add([pscustomobject]@{ Label='本期评论'; Value="$($summaryMatch.Groups[1].Value) 条" })
    $stats.Add([pscustomobject]@{ Label='项目与线索'; Value="$($summaryMatch.Groups[2].Value) 项" })
  } elseif ($meta.Summary) {
    $stats.Add([pscustomobject]@{ Label='本期摘要'; Value=[string]$meta.Summary })
  }
  $classificationMatch = [regex]::Match([string]$meta.ClassificationSummary, '已知工具（已分类）：\s*(\d+)\s*项；名称已识别待分类：\s*(\d+)\s*项；元数据/身份待核验：\s*(\d+)\s*项；待核验线索合计：\s*(\d+)\s*项')
  if ($classificationMatch.Success) {
    $stats.Add([pscustomobject]@{ Label='已分类'; Value="$($classificationMatch.Groups[1].Value) 项" })
    $stats.Add([pscustomobject]@{ Label='待核验'; Value="$($classificationMatch.Groups[4].Value) 项" })
  }
  $currentClassification = [regex]::Match([string]$meta.ClassificationSummary, '人工目录已分类：\s*(\d+)\s*项；标题(?:\+正文双信号)?自动分类：\s*(\d+)\s*项；待人工复核：\s*(\d+)\s*项')
  if ($currentClassification.Success) {
    $stats.Add([pscustomobject]@{ Label='人工分类'; Value="$($currentClassification.Groups[1].Value) 项" })
    $autoLabel = if ($meta.ClassificationSummary -match '双信号') { '双信号自动分类（历史口径）' } else { '标题自动分类' }
    $stats.Add([pscustomobject]@{ Label=$autoLabel; Value="$($currentClassification.Groups[2].Value) 项" })
    $stats.Add([pscustomobject]@{ Label='待人工复核'; Value="$($currentClassification.Groups[3].Value) 项" })
  }

  $categoryRows = @()
  $tables = [regex]::Matches($html, '(?is)<table\b[^>]*>.*?</table>')
  if ($tables.Count -gt 0) {
    $catRows = [regex]::Matches($tables[0].Value, '(?is)<tr\b[^>]*>(.*?)</tr>')
    foreach ($row in $catRows) {
      $cells = [regex]::Matches($row.Groups[1].Value, '(?is)<t[dh]\b[^>]*>(.*?)</t[dh]>')
      if ($cells.Count -ge 2) {
        $category = Convert-HtmlFragmentToText $cells[0].Groups[1].Value
        $count = Convert-HtmlFragmentToText $cells[1].Groups[1].Value
        if ($category -and $category -ne '分类' -and $count -match '^\d+$') {
          $categoryRows += [pscustomobject]@{ Category=$category; Count=$count }
        }
      }
    }
  }

  $toolCards = New-Object System.Collections.Generic.List[string]
  if ($tables.Count -gt 1) {
    $detailRows = [regex]::Matches($tables[1].Value, '(?is)<tr\b[^>]*>(.*?)</tr>')
    foreach ($row in $detailRows) {
      $cells = [regex]::Matches($row.Groups[1].Value, '(?is)<td\b[^>]*>(.*?)</td>')
      if ($cells.Count -lt 7) { continue }
      $nameHtml = $cells[0].Groups[1].Value
      $nameAnchor = [regex]::Match($nameHtml, '(?is)<a\b[^>]*>(.*?)</a>')
      $name = if ($nameAnchor.Success) { Convert-HtmlFragmentToText $nameAnchor.Groups[1].Value } else { Convert-HtmlFragmentToText $nameHtml }
      if (-not $name -or $name -match '^工具 / Issue$') { continue }
      $category = Convert-HtmlFragmentToText $cells[1].Groups[1].Value
      $intro = Convert-HtmlFragmentToText $cells[2].Groups[1].Value
      $projectLink = ''
      $projectAnchor = [regex]::Match($cells[3].Groups[1].Value, '(?is)<a\b[^>]*href=["'']([^"'']+)["''][^>]*>.*?</a>')
      if ($projectAnchor.Success) { $projectLink = [System.Net.WebUtility]::HtmlDecode($projectAnchor.Groups[1].Value) }
      $created = Convert-HtmlFragmentToText $cells[4].Groups[1].Value
      $commented = Convert-HtmlFragmentToText $cells[5].Groups[1].Value
      $status = Convert-HtmlFragmentToText $cells[6].Groups[1].Value
      $issueAnchor = [regex]::Match($cells[0].Groups[1].Value, '(?is)<a\b[^>]*href=["'']([^"'']+)["''][^>]*>.*?</a>')
      $issueLink = if ($issueAnchor.Success) { [System.Net.WebUtility]::HtmlDecode($issueAnchor.Groups[1].Value) } else { '' }
      $issueNumber = if ($issueLink -match '/issues/(\d+)') { $Matches[1] } else { '' }
      $original = $issueByNumber[[string]$issueNumber]
      if (-not $original -or -not (Test-SelfIntroIssueTitle ([string]$original.title))) { continue }
      if (Test-ExcludedIssue ([string]$issueNumber)) { continue }
      $name = [string]$original.title
      $createdText = if ($created) { "投稿 $created" } else { '投稿时间待核验' }
      $commentText = if ($commented) { "最近评论 $commented" } else { '' }
      $safeName = & $esc $name
      $safeCategory = & $esc $category
      $safeIntro = New-BodyHtml ([string]$original.body)
      $safeStatus = & $esc $status
      $safeMeta = & $esc (($createdText, $commentText | Where-Object { $_ }) -join ' · ')
      $issueHtml = if ($issueLink) { "<a class=`"rss-issue`" href=`"$(& $esc $issueLink)`" target=`"_blank`" rel=`"noopener`">Issue #$issueNumber ↗</a>" } else { '' }
      $projectHtml = if ($projectLink) { "<a class=`"rss-project`" href=`"$(& $esc $projectLink)`" target=`"_blank`" rel=`"noopener`">打开项目 ↗</a>" } else { '' }
      $toolCards.Add("<article class=`"rss-tool`"><div class=`"rss-card-top`"><span class=`"rss-category`">$(New-CategoryIcon $category 'rss-ico')$safeCategory</span>$issueHtml</div><h3>$safeName</h3><p>$safeIntro</p><div class=`"rss-status`">$safeStatus</div><div class=`"rss-card-bottom`"><span>$safeMeta</span>$projectHtml</div></article>")
    }
  }

  $body = New-Object System.Text.StringBuilder
  [void]$body.AppendLine('<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><title>周刊工具统计</title>')
  [void]$body.AppendLine('<style>body{margin:0;background:#f4f6f4;color:#172638;font:15px/1.65 -apple-system,BlinkMacSystemFont,"Segoe UI","Microsoft YaHei",sans-serif}.rss-shell{max-width:1180px;margin:0 auto;padding:22px 20px 40px}.rss-head{background:#10243a;color:#f5f7f8;border-radius:14px;padding:20px 18px;margin-bottom:14px}.rss-kicker{font-size:10px;letter-spacing:.12em;color:#d7fa70;text-transform:uppercase}.rss-head h1{font-size:24px;line-height:1.25;margin:7px 0}.rss-range{font-size:12px;color:#c5d0d9}.rss-open{display:inline-block;margin-top:12px;background:#d7fa70;color:#1b2a23;text-decoration:none;font-weight:700;font-size:12px;padding:8px 12px;border-radius:7px}.rss-stats{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:7px;margin:12px 0}.rss-stat{background:#fff;border:1px solid #dce4e9;border-radius:9px;padding:9px 10px;font-size:12px}.rss-stat strong{display:block;font-size:10px;color:#687789;margin-bottom:2px}.rss-stat-value{display:block;font-size:15px;font-weight:750;color:#172638;line-height:1.35;overflow-wrap:anywhere}.rss-sync{background:#e7eeea;border-radius:9px;padding:10px 12px;margin:12px 0;font-size:12px;color:#536359}.rss-section-title{font-size:17px;margin:22px 2px 10px}.rss-category-list{display:flex;flex-wrap:wrap;gap:6px;margin:0 0 14px}.rss-category-pill{background:#e4eeea;color:#176b70;padding:4px 8px;border-radius:999px;font-size:11px}.rss-tools{display:grid;grid-template-columns:repeat(auto-fill,minmax(320px,1fr));gap:12px}.rss-tool{background:#fff;border:1px solid #dce4e9;border-radius:11px;padding:12px;min-width:0;break-inside:avoid}.rss-card-top,.rss-card-bottom{display:flex;justify-content:space-between;align-items:center;gap:8px}.rss-category{display:inline-flex;align-items:center;gap:4px;font-size:10px;font-weight:700;color:#176b70;background:#e8f1ed;border-radius:5px;padding:3px 6px}.rss-ico{width:11px;height:11px;flex:0 0 auto;stroke:currentColor;stroke-width:1.8;fill:none;stroke-linecap:round;stroke-linejoin:round}.rss-issue,.rss-project{font-size:10px;color:#176b70;text-decoration:none}.rss-tool h3{font-size:15px;line-height:1.35;margin:10px 0 5px;overflow-wrap:anywhere}.rss-tool p{font-size:12px;color:#566779;margin:0 0 9px;overflow-wrap:anywhere}.rss-status{font-size:10px;color:#687789;border-top:1px solid #edf0f1;padding-top:7px}.rss-card-bottom{margin-top:7px;align-items:flex-end;font-size:10px;color:#84909a}.rss-card-bottom span{min-width:0}.rss-project{font-weight:700;white-space:nowrap}.rss-method{margin-top:18px;background:#fff;border:1px solid #dce4e9;border-radius:10px;padding:12px;font-size:11px;color:#687789}.rss-method h2{font-size:13px;color:#172638;margin:0 0 6px}.rss-method p{margin:4px 0}.rss-foot{font-size:10px;color:#84909a;margin:12px 2px}@media(max-width:560px){.rss-shell{padding:10px 10px 24px}.rss-head{padding:17px 15px;border-radius:12px}.rss-head h1{font-size:21px}.rss-stats{grid-template-columns:1fr 1fr;gap:6px}.rss-stat{padding:8px;font-size:11px}.rss-tools{grid-template-columns:1fr;gap:8px}.rss-tool{padding:11px}.rss-tool h3{font-size:15px}.rss-section-title{margin-top:18px}}@media(min-width:561px){.rss-shell{padding-top:24px}}@media(prefers-color-scheme:dark){body{background:#111923;color:#edf2f5}.rss-head{background:#0b1c2d}.rss-stat,.rss-tool,.rss-method{background:#182431;border-color:#30404d;color:#edf2f5}.rss-tool p,.rss-sync,.rss-method{color:#b6c2cc}.rss-status{border-color:#30404d}.rss-stat strong,.rss-card-bottom,.rss-foot{color:#a0acb8}.rss-stat-value{color:#edf2f5}}</style></head><body><main class="rss-shell">')
  [void]$body.AppendLine("<header class=`"rss-head`"><div class=`"rss-kicker`">RUANYF WEEKLY · TOOL DIGEST</div><h1>$(& $esc $meta.Title)</h1><div class=`"rss-range`">$(& $esc $weekRange)</div><a class=`"rss-open`" href=`"$(& $esc $reportUrl)`">打开网页完整周报 ↗</a></header>")
  [void]$body.AppendLine('<section class="rss-stats" aria-label="本期统计">')
  foreach ($stat in $stats) {
    [void]$body.AppendLine("<div class=`"rss-stat`"><strong>$(& $esc $stat.Label)</strong><span class=`"rss-stat-value`">$(& $esc $stat.Value)</span></div>")
  }
  [void]$body.AppendLine('</section>')
  if ($meta.ClassificationSummary) { [void]$body.AppendLine("<div class=`"rss-sync`">$(& $esc $meta.ClassificationSummary)</div>") }
  if ($meta.SyncSummary) { [void]$body.AppendLine("<div class=`"rss-sync`">$(& $esc $meta.SyncSummary)</div>") }
  if ($categoryRows.Count -gt 0) {
    [void]$body.AppendLine('<h2 class="rss-section-title">分类概览</h2><div class="rss-category-list">')
    foreach ($item in $categoryRows) { [void]$body.AppendLine("<span class=`"rss-category-pill`">$(New-CategoryIcon $item.Category 'rss-ico')$(& $esc $item.Category) · $($item.Count)</span>") }
    [void]$body.AppendLine('</div>')
  }
  [void]$body.AppendLine("<h2 class=`"rss-section-title`">本周工具线索（$($toolCards.Count)）</h2><section class=`"rss-tools`">")
  foreach ($card in $toolCards) { [void]$body.AppendLine($card) }
  [void]$body.AppendLine('</section>')
  [void]$body.AppendLine('<section class="rss-method"><h2>统计口径</h2><p>数据来自 GitHub Issues API（gh CLI 认证分页拉取 Issue 投稿帖）与本地 Issue 元数据缓存；窗口统计按 Issue 创建时间，无 RSS 最近 100 条容量上限；仅统计工具自荐投稿。</p><p>重复 Issue 合并；待核验项目的名称、分类、介绍和项目链接仍需人工复核。投稿时间取 Issue 创建时间。</p></section>')
  [void]$body.AppendLine("<div class=`"rss-foot`">生成时间：$($meta.Generated.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')) Asia/Shanghai · <a href=`"$(& $esc $BaseUrl)`">周刊工具库首页</a></div></main></body></html>")
  return $body.ToString()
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
  if ($html -match '<li>(?:本次同步|本期|本周)[^<]*(?:RSS Issue|RSS 评论)：([^<]+)') { $summary = $Matches[1].Trim() }
  elseif ($script:PeriodData -and $f.BaseName -eq "$($script:PeriodData.stamp)-tools") {
    $summary = "自荐 Issue $($script:PeriodData.counts.selfIntroPosts) 条；工具项目及线索：$($script:PeriodData.counts.projects) 项。"
  }
  $classificationSummary = ''
  if ($html -match '<li>((?:人工目录已分类：|已知工具（已分类）：)[^<]+)</li>') { $classificationSummary = [System.Net.WebUtility]::HtmlDecode($Matches[1]) }
  elseif ($script:PeriodData -and $f.BaseName -eq "$($script:PeriodData.stamp)-tools") {
    $titleCount = @($script:PeriodData.rows | Where-Object 分类依据 -eq '标题').Count
    $bodyCount = @($script:PeriodData.rows | Where-Object 分类依据 -eq '正文兜底').Count
    $classificationSummary = "人工目录已分类：$($script:PeriodData.counts.manual) 项；自动分类（标题优先，正文兜底）：$($script:PeriodData.counts.auto) 项（标题 $titleCount，正文兜底 $bodyCount）；待人工复核：$($script:PeriodData.counts.pending) 项"
  }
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
  Set-Content -Path (Join-Path $weekly "$($m.Name).html") -Value (Clean-Links $raw) -Encoding utf8 -NoNewline
}

# ── 目录：仅展示标题含「自荐」的 Issue 投稿，完整保留标题和正文。
$selfIntroPattern = '自荐'
$nonToolPattern = '文章|资料|招聘|勘误|错别字|事实错误|错误指正|404|撤回|已关闭|测试'
$issueAliases = @{ '14417'='14416'; '12447'='12442'; '12710'='12737'; '13710'='13728' }
function Get-CanonicalIssueNumber([string]$Number) {
  if ($issueAliases.ContainsKey($Number)) { return [string]$issueAliases[$Number] }
  return $Number
}
$issueByNumber = @{}
foreach ($iss in $issues) { if ($iss.number) { $issueByNumber[[string]$iss.number] = $iss } }
$catalogByIssue = @{}
foreach ($c in $catalog) { $catalogByIssue[[string]$c.issue] = $c }
. (Join-Path $PSScriptRoot 'classify.ps1')
. (Join-Path $PSScriptRoot 'exclusions.ps1')

$catRows = foreach ($c in $catalog) {
  $canonicalIssue = Get-CanonicalIssueNumber ([string]$c.issue)
  $iss = $issueByNumber[$canonicalIssue]
  if (-not $iss -or [string]$iss.title -notmatch $selfIntroPattern) { continue }
  if (Test-ExcludedIssue ([string]$c.issue)) { continue }
  if ([string]$iss.title -match $nonToolPattern -or (Test-NonToolSubmission ([string]$iss.title))) { continue }
  [pscustomobject]@{
    Category = $c.category
    Name     = [string]$iss.title
    Intro    = [string]$iss.body
    Body     = [string]$iss.body
    Links    = Get-ExtractedLinks ([string]$iss.body)
    Issue    = "https://github.com/ruanyf/weekly/issues/$canonicalIssue"
    Created  = if ($iss) { ([datetimeoffset]$iss.created).ToOffset($zone).ToString('yyyy-MM-dd') } else { '' }
    Title    = if ($iss) { [string]$iss.title } else { '' }
  }
}

# ── 补充目录未收录的自荐 Issue；分类先标题，未命中或冲突再正文。
. (Join-Path $PSScriptRoot 'classify.ps1')
. (Join-Path $PSScriptRoot 'exclusions.ps1')
$catalogIssues = @{}
foreach ($c in $catalog) { $catalogIssues[(Get-CanonicalIssueNumber ([string]$c.issue))] = $true }
$autoRows = foreach ($iss in $issues) {
  $num = [string]$iss.number
  if ($catalogIssues.ContainsKey($num)) { continue }
  if (Test-ExcludedIssue $num) { continue }
  if (-not $iss.title -or -not $iss.created -or [string]$iss.title -notmatch $selfIntroPattern) { continue }
  if ([string]$iss.title -match $nonToolPattern) { continue }
  # 文章 / 资料投稿不是工具，正文里的技术词不构成工具分类依据。
  if (Test-NonToolSubmission ([string]$iss.title)) { continue }
  $bodyText = [string]$iss.body
  $auto = Get-CategoryByPriority -Title ([string]$iss.title) -Body $bodyText
  [pscustomobject]@{
    Category = if ($auto) { $auto.Category } else { '待分类（名称已识别）' }
    Name     = [string]$iss.title
    Intro    = $bodyText
    Body     = $bodyText
    Links    = Get-ExtractedLinks $bodyText
    Issue    = "https://github.com/ruanyf/weekly/issues/$num"
    Created  = ([datetimeoffset]$iss.created).ToOffset($zone).ToString('yyyy-MM-dd')
    Title    = [string]$iss.title
    Verified = [bool]$auto
    Reason   = if ($auto) { '' } else { $script:LastClassification.Reason }
  }
}
$catRows = @($catRows) + @($autoRows)

# ── 本周新增：以北京时间本周一 00:00 为界（与周报口径一致）
$todayLocal = [datetimeoffset]::Now.ToOffset($zone)
$weekStart = [datetimeoffset]::new($todayLocal.Year, $todayLocal.Month, $todayLocal.Day, 0, 0, 0, $zone).AddDays(-(([int]$todayLocal.DayOfWeek + 6) % 7))
$weekStartDate = $weekStart.ToString('yyyy-MM-dd')
# 当日周报：直接使用报告项目集合，避免按日历日期另算一套数量。
$dailyIssueSet = @{}
foreach ($row in @($script:PeriodData.rows)) { if ($row.Issue) { $dailyIssueSet[[string]$row.Issue] = $true } }
$catRows = @(foreach ($r in $catRows) {
  $isNew = $false
  if ($r.Created) {
    # catalog / Issue API 的日期字段已经统一为北京时间日期 yyyy-MM-dd，直接比较避免主机本地时区转换偏移。
    $isNew = ([string]$r.Created -ge $weekStartDate -and [string]$r.Created -match '^\d{4}-\d{2}-\d{2}$')
  }
  $r | Add-Member -NotePropertyName IsNew -NotePropertyValue $isNew -Force -PassThru |
        Add-Member -NotePropertyName InDailyReport -NotePropertyValue ($dailyIssueSet.ContainsKey([string]$r.Issue)) -Force -PassThru
})
$newThisWeek = @($catRows | Where-Object { $_.IsNew })
$dailyReportRows = @($catRows | Where-Object { $_.InDailyReport })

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
if ($sync.coverageGap) { $syncNote += ' 源接口窗口未覆盖完整检查点。' }
if ($sync.checkpointHeld) { $syncNote += ' Issue 刷新失败，保留数据检查点，下一轮重试。' }

# ── 样式表
$css = @'
:root{--ink:#152337;--muted:#687789;--line:#d9e1e8;--accent:#d7fa70;--accent-ink:#1b2a23;--teal:#176b70;--paper:#fff;--canvas:#f3f5f3;--navy:#10243a;--soft:#e9efec}
*{box-sizing:border-box}
:root{color-scheme:light;scroll-behavior:smooth;scroll-padding-top:24px}
*{box-sizing:border-box}body{margin:0;background:var(--canvas);color:var(--ink);font:15px/1.6 system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif}a{color:inherit;text-decoration:none}button,input,select{font:inherit}button{color:inherit}
.wrap{width:min(1320px,100% - 48px);margin:0 auto}.topbar{background:var(--navy);color:#f3f6f8;border-bottom:4px solid var(--accent)}header{background:var(--navy);color:#f3f6f8;border-bottom:4px solid var(--accent)}.topbar-inner{min-height:72px;display:flex;align-items:center;justify-content:space-between;gap:24px}.brand{display:inline-flex;align-items:center;gap:10px;font-weight:800;letter-spacing:.01em;font-size:19px}.brand small{display:block;color:#aab8c5;font-size:11px;font-weight:500;letter-spacing:.12em}.main-nav{display:flex;align-items:center;gap:8px}.main-nav a{color:#dbe4ea;padding:8px 12px;border-radius:999px;font-size:13px}.main-nav a:hover{background:#243d55;color:#fff}.main-nav .nav-feed{background:var(--accent);color:var(--accent-ink);font-weight:750}
.hero{padding:42px 0 30px;display:grid;grid-template-columns:1fr auto;align-items:end;gap:28px}.eyebrow{font-size:11px;letter-spacing:.16em;text-transform:uppercase;color:var(--teal);font-weight:800}.hero h1{font-size:clamp(34px,5vw,58px);line-height:1.04;letter-spacing:-.045em;margin:12px 0 12px;max-width:760px}.hero-copy{font-size:16px;color:var(--muted);max-width:640px;margin:0}.hero-stat{border-left:1px solid #cbd5d4;padding:4px 0 4px 26px;min-width:185px}.hero-stat strong{font-size:38px;line-height:1;color:var(--teal);display:block;letter-spacing:-.05em}.hero-stat span{font-size:12px;color:var(--muted)}
.latest-strip{display:flex;align-items:center;justify-content:space-between;gap:18px;background:#e5ece7;border:1px solid #d5dfd9;padding:14px 18px;border-radius:12px;margin:0 0 34px}.latest-label{font-size:10px;text-transform:uppercase;letter-spacing:.12em;color:#627466;font-weight:800}.latest-strip strong{font-size:16px}.latest-strip .latest-meta{color:var(--muted);font-size:12px}.latest-action{background:var(--navy);color:#fff;padding:8px 13px;border-radius:7px;font-size:12px;font-weight:700;white-space:nowrap}.latest-action:hover{background:var(--teal);text-decoration:none}
.discovery-head{display:flex;justify-content:space-between;align-items:end;gap:20px;margin-bottom:17px}.discovery-head h2{font-size:28px;line-height:1.1;margin:0;letter-spacing:-.03em}.discovery-head p{color:var(--muted);margin:7px 0 0;font-size:13px}.freshness{font-size:11px;color:var(--muted);text-align:right}.search-box{display:flex;align-items:center;gap:12px;background:#fff;border:1px solid #cbd6d5;border-radius:12px;padding:5px 7px 5px 17px;box-shadow:0 7px 24px rgba(20,40,56,.06);margin-bottom:17px}.search-icon{display:flex;color:#768b8e}.search-box input{flex:1;min-width:0;border:0;outline:0;background:transparent;padding:11px 0;font-size:16px}.search-box input::placeholder{color:#9aa6ad}.search-box:focus-within{outline:3px solid #c7e2db;border-color:var(--teal)}.search-box button{border:0;border-radius:8px;background:#eef2ef;padding:8px 12px;cursor:pointer;font-size:12px}.search-box button:disabled{opacity:.45;cursor:default}.key-hint{font-size:10px;color:#829097;white-space:nowrap;padding-right:8px}.key-hint kbd{border:1px solid #d9dfdf;background:#f7f8f6;border-radius:4px;padding:2px 4px;font:inherit;color:#596970}
.discovery-layout{display:grid;grid-template-columns:210px minmax(0,1fr);gap:22px;align-items:start}.category-rail{position:sticky;top:18px;padding:10px;background:#e8eeeb;border:1px solid #d9e1dd;border-radius:12px}.rail-title{font-size:10px;text-transform:uppercase;letter-spacing:.13em;color:#74817d;font-weight:800;padding:5px 9px 9px}.category-option{display:flex;width:100%;justify-content:space-between;align-items:center;gap:8px;border:0;background:transparent;text-align:left;border-radius:8px;padding:9px 10px;font-size:12px;cursor:pointer}.category-option:hover{background:#f8faf8}.category-option[aria-pressed="true"]{background:var(--navy);color:#fff;font-weight:700}.category-option .count{color:#73817d;font-size:11px}.opt-label{display:flex;align-items:center;gap:7px;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.category-option[aria-pressed="true"] .count{color:var(--accent)}.category-option-new:not([aria-pressed="true"]){color:var(--teal);font-weight:750}.category-option-daily:not([aria-pressed="true"]){color:#a8451f;font-weight:800}.category-option-daily:not([aria-pressed="true"]) .count{color:#a8451f}.new-badge{align-self:flex-start;display:inline-flex;align-items:center;gap:4px;margin-top:9px;background:#f0f6d6;color:#556b12;border:1px solid #dceaa9;border-radius:999px;padding:3px 8px;font-size:10px;font-weight:750}.new-badge-daily{background:#fdeade;color:#a8451f;border-color:#f3cdb4}.new-badge+h3{margin-top:7px}
.results-toolbar{display:flex;justify-content:space-between;align-items:center;gap:12px;margin:0 0 12px}.result-count{font-size:12px;color:var(--muted)}.view-controls{display:flex;gap:8px;align-items:center}.view-controls select{border:1px solid var(--line);background:#fff;border-radius:7px;padding:7px 9px;font-size:12px;color:#41515f}.view-toggle{border:1px solid var(--line);background:#fff;border-radius:7px;padding:6px 9px;cursor:pointer;color:#5f6f79;font-size:12px}.view-toggle[aria-pressed="true"]{background:var(--navy);color:#fff;border-color:var(--navy)}
 .tool-grid{display:grid;grid-template-columns:1fr;gap:12px}.tool-card[hidden]{display:none!important}.tool-card{display:flex;flex-direction:column;min-height:0;background:#fff;border:1px solid var(--line);border-radius:12px;padding:16px 18px;box-shadow:0 2px 9px rgba(20,39,56,.025);transition:border-color .16s ease,box-shadow .16s ease}.tool-card:hover{border-color:#aabdb9;box-shadow:0 12px 24px rgba(20,39,56,.08)}.card-top{display:flex;align-items:center;justify-content:space-between;gap:8px}.tool-category{display:inline-flex;align-items:center;gap:5px;min-width:0;max-width:calc(100% - 76px);font-size:10px;letter-spacing:.02em;color:var(--teal);font-weight:750;background:#e8f1ed;padding:4px 7px;border-radius:5px}.issue-link{flex:0 0 auto;white-space:nowrap;font-size:10px;color:#7c8994}.tool-category>span{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.tool-card h3{font-size:19px;line-height:1.35;margin:12px 0;letter-spacing:-.015em}.tool-card p{font-size:13px;line-height:1.75;color:#526273;margin:0 0 14px;white-space:pre-wrap;overflow-wrap:anywhere}.full-body{font-size:14px;line-height:1.78;color:#3d4e60;overflow-wrap:anywhere;word-break:break-word}.body-rich{white-space:pre-wrap}.body-rich strong{color:#182a3d;font-weight:750}.body-rich code{display:inline-block;padding:1px 5px;border:1px solid #dce5ea;border-radius:5px;background:#f1f5f7;color:#536475;font:12px/1.5 ui-monospace,SFMono-Regular,Consolas,monospace}.body-rich a{color:var(--teal);text-decoration:underline;text-underline-offset:2px}.body-heading{display:block;margin:12px 0 4px;color:#182a3d;font-weight:750}.body-bullet{color:var(--teal);font-weight:800}.body-rich img.body-image{display:block;max-width:100%;height:auto;margin:10px 0;border:1px solid var(--line);border-radius:8px;background:#f7f9fa}.source-links{display:flex;flex-wrap:wrap;gap:7px;margin:0 0 14px}.source-chip{display:inline-flex;max-width:100%;align-items:center;border:1px solid #c8e2dc;background:#e6f3f0;color:#0f7a72;border-radius:8px;padding:5px 9px;font-size:11px;overflow-wrap:anywhere;word-break:break-word}.source-chip:hover{text-decoration:underline}.card-footer{margin-top:auto;border-top:1px solid #edf0f1;padding-top:9px;display:flex;justify-content:space-between;align-items:center;gap:8px}.tool-date{font-size:10px;color:#89949d}.card-action{font-size:11px;font-weight:750;color:var(--teal)}.card-action:hover{text-decoration:underline}.tool-grid.list-view{grid-template-columns:1fr}.tool-grid.list-view .tool-card{display:flex;flex-direction:column;align-items:stretch}.tool-grid.list-view .tool-card h3{margin:12px 0}.tool-grid.list-view .tool-card p{display:block;margin-bottom:14px}.empty-state{display:none;text-align:center;padding:42px 20px;border:1px dashed #bbc9c7;border-radius:12px;color:var(--muted);background:#fff}
 .homepage-limit{margin:14px 0 0;color:var(--muted);font-size:12px;text-align:center}.homepage-limit a{color:var(--teal);font-weight:750}.catalog-pager{display:flex;justify-content:center;align-items:center;gap:12px;margin:18px 0 0}.catalog-pager button{border:1px solid var(--line);background:#fff;border-radius:999px;padding:8px 16px;color:var(--teal);font-size:12px;font-weight:750;cursor:pointer}.catalog-pager button:hover:not(:disabled){background:var(--teal-bg);border-color:#b8d8d1}.catalog-pager button:disabled{opacity:.4;cursor:default}.catalog-pager span{min-width:90px;text-align:center;color:var(--muted);font-size:12px}.pager-jump{display:inline-flex;align-items:center;gap:6px;color:var(--muted);font-size:12px}.pager-jump input{width:62px;border:1px solid var(--line);border-radius:7px;padding:6px 8px;font:inherit;font-size:12px;text-align:center;background:#fff}.support-sections{display:grid;grid-template-columns:1.1fr .9fr;gap:22px;margin:54px 0 0}.support-section h2{font-size:16px;margin:0 0 12px}.report-list{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px;padding:0;margin:0;list-style:none}.report-list li{background:#fff;border:1px solid var(--line);border-radius:9px;padding:10px 12px}.report-list li a{font-size:12px;font-weight:750}.report-list .sub{font-size:10px;margin-top:4px;line-height:1.4}.report-list .badge{display:none}.methodology{background:#fff;border:1px solid var(--line);border-radius:10px;padding:13px 15px}.methodology summary{cursor:pointer;font-weight:700;font-size:12px}.methodology ul{padding-left:18px;margin:10px 0 0;color:var(--muted);font-size:11px}.methodology li+li{margin-top:5px}footer{margin:36px 0 0;padding:18px 0 24px;border-top:1px solid var(--line);color:var(--muted);font-size:11px}
.ico{width:14px;height:14px;flex:0 0 auto;stroke:currentColor;stroke-width:1.8;fill:none;stroke-linecap:round;stroke-linejoin:round}.ico-sm{width:12px;height:12px;stroke-width:2}.new-badge .ico{width:11px;height:11px;stroke-width:2}.brand-mark{width:26px;height:26px;flex:0 0 auto}.ico-lg{width:19px;height:19px;stroke-width:1.7}.skip-link{position:absolute;left:-9999px;top:auto}.skip-link:focus{left:12px;top:12px;z-index:20;background:#fff;padding:10px;border:2px solid var(--teal)}
button:focus-visible,a:focus-visible,select:focus-visible{outline:3px solid #a8d8c8;outline-offset:2px}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{scroll-behavior:auto!important;transition-duration:.01ms!important;animation-duration:.01ms!important}}
@media (max-width:1000px){.tool-grid{grid-template-columns:1fr}.discovery-layout{grid-template-columns:185px minmax(0,1fr);gap:16px}}
@media (max-width:700px){.wrap{width:min(100% - 28px,520px)}.topbar-inner{min-height:60px;align-items:center}.brand{font-size:15px}.brand small{font-size:9px}.main-nav{gap:2px}.main-nav a{padding:7px 8px;font-size:11px}.main-nav a:nth-child(2){display:none}.hero{grid-template-columns:1fr;padding:30px 0 22px;gap:16px}.hero h1{font-size:38px}.hero-copy{font-size:14px}.hero-stat{border-left:0;border-top:1px solid #cbd5d4;padding:12px 0 0;display:flex;align-items:baseline;gap:10px}.hero-stat strong{font-size:28px}.latest-strip{margin-bottom:25px;padding:12px 13px}.latest-strip strong{font-size:14px}.latest-meta{font-size:10px!important}.latest-action{font-size:10px;padding:7px 9px}.discovery-head{align-items:flex-start}.discovery-head h2{font-size:24px}.freshness{font-size:9px;max-width:116px}.search-box{gap:8px;padding-left:11px}.search-box input{font-size:14px}.key-hint{display:none}.discovery-layout{grid-template-columns:1fr;gap:10px}.category-rail{position:static;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:3px;overflow:visible;white-space:normal;padding:7px}.rail-title{grid-column:1/-1}.category-option{width:100%;padding:7px 9px;font-size:10px}.category-option .count{margin-left:3px}.results-toolbar{align-items:center}.tool-grid{grid-template-columns:1fr;gap:9px}.tool-card{min-height:0;padding:13px 14px}.tool-card h3{margin-top:10px}.tool-grid.list-view .tool-card{display:flex;align-items:stretch}.tool-grid.list-view .card-top{order:0}.tool-grid.list-view .tool-card h3{order:1}.tool-grid.list-view .tool-card p{order:2;display:-webkit-box;margin-bottom:12px}.tool-grid.list-view .card-footer{order:3;flex-direction:row;align-items:center;border-top:1px solid #edf0f1;padding-top:9px}.support-sections{grid-template-columns:1fr;gap:26px;margin-top:38px}.report-list{grid-template-columns:1fr 1fr}.support-section h2{font-size:15px}.brand-mark{width:22px;height:22px}.opt-label{gap:5px}.opt-label .ico{width:12px;height:12px}.tool-category{gap:4px}.tool-category .ico-sm{width:11px;height:11px}}
@media (max-width:390px){.main-nav a{font-size:10px;padding:6px}.hero h1{font-size:34px}.view-controls select{max-width:116px}.report-list{grid-template-columns:1fr}}
.mark-btn{border:1px solid var(--line);background:#fff;border-radius:7px;padding:4px 8px;font-size:11px;cursor:pointer;color:#5f6f79;white-space:nowrap}
.mark-btn:hover{border-color:#aabdb9}.mark-btn[aria-pressed="true"]{background:#e6f3f0;border-color:#b8d8d1;color:var(--teal);font-weight:750}
.card-ops{display:flex;align-items:center;gap:6px;flex-wrap:wrap}.mark-glyph{font-size:11px;color:var(--teal)}
.tool-card.is-read{background:#fbfcfb}.tool-card.is-read .full-body{color:#6b7b8a}
.sync-panel{margin-top:12px;padding-top:8px;border-top:1px solid #d5dfd9}.sync-status{font-size:11px;color:var(--muted);margin:4px 8px 6px}.sync-status[data-state="ok"]{color:var(--teal)}.sync-status[data-state="error"]{color:#a8451f}
.sync-config{margin:4px 8px 8px}.sync-config summary{cursor:pointer;font-size:11px;font-weight:700}.sync-config label{display:block;font-size:10px;color:var(--muted);margin:6px 0 0}.sync-config input{width:100%;border:1px solid var(--line);border-radius:6px;padding:5px 6px;font-size:11px;margin-top:2px}
.sync-btn{border:1px solid var(--line);border-radius:6px;background:#fff;padding:4px 8px;font-size:11px;cursor:pointer;margin-top:5px}.sync-btn.ghost{background:transparent}.sync-btn.wide{display:block;width:100%}
.sync-actions{display:flex;gap:5px;flex-wrap:wrap;margin:0 8px}.sync-hint{font-size:10px;color:var(--muted);margin:4px 8px}
'@
Set-Content -Path (Join-Path $docs 'site.css') -Value $css -Encoding utf8
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'site.js') -Destination (Join-Path $docs 'site.js') -Force
Set-Content -Path (Join-Path $docs '.nojekyll') -Value '' -Encoding ascii
# favicon：与头部品牌标记同形的 SVG，避免额外位图请求或 404。
Set-Content -Path (Join-Path $docs 'icon.svg') -Value $script:SiteIconSvg -Encoding utf8 -NoNewline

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
AddLine "<link rel=`"preload`" as=`"fetch`" href=`"catalog.json?v=$cssVersion`">"
AddLine '<link rel="icon" href="icon.svg" type="image/svg+xml"><link rel="alternate" type="application/rss+xml" title="周刊工具统计 RSS" href="feed.xml">'
AddLine '</head><body>'
AddLine '<a class="skip-link" href="#directory">跳转到工具目录</a>'
AddLine '<header><div class="wrap topbar-inner"><a class="brand" href="./"><svg class="brand-mark" viewBox="0 0 32 32" aria-hidden="true" focusable="false"><rect width="32" height="32" rx="8" fill="#d7fa70"/><path d="M8 11l3 10 3-7 3 7 3-10" fill="none" stroke="#10243a" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg><span>周刊工具库<small>RUANYF WEEKLY · TOOLS</small></span></a><nav class="main-nav" aria-label="主导航"><a href="#directory">发现工具</a><a href="#reports">周报归档</a><a class="nav-feed" href="feed.xml">RSS 订阅</a></nav></div></header>'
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
  AddLine "<section class='latest-strip' aria-label='最新周报'><div><div class='latest-label'>最新统计 · $latestDate</div><strong>$latestSummary</strong><div class='latest-meta'>目录收录 $($catRows.Count) 项 · RSS 快照 $($items.Count) 条</div></div><a class='latest-action' href='$latestLink'>打开完整周报 ↗</a></section>"
}

# 搜索、分类筛选、排序与卡片/列表视图
AddLine "<section id=`"directory`" aria-labelledby=`"directory-title`"><div class=`"discovery-head`"><div><h2 id=`"directory-title`">工具发现</h2><p>搜索名称、完整 Issue 正文或编号；分类可组合浏览。</p></div><div class=`"freshness`">Issue 快照：$snapMin — $snapMax<br>UTC+8 · GitHub API 分页拉取 · 自荐投稿口径</div></div>"
AddLine '<div class="search-box"><span class="search-icon" aria-hidden="true"><svg class="ico ico-lg" viewBox="0 0 24 24" aria-hidden="true" focusable="false"><circle cx="11" cy="11" r="7.5"/><line x1="21" y1="21" x2="16.3" y2="16.3"/></svg></span><input id="tool-search" type="search" placeholder="试试：本地知识库、截图、AI Agent…" aria-label="搜索工具、功能说明或 Issue 编号" autocomplete="off"><span class="key-hint"><kbd>Ctrl</kbd>/<kbd>⌘</kbd> <kbd>K</kbd></span><button id="clear-search" type="button" disabled>清除</button></div>'
AddLine '<div class="discovery-layout"><aside class="category-rail" aria-label="按分类筛选"><div class="rail-title">分类</div>'
$groupIndex = 0
AddLine "<button class='category-option' type='button' data-filter='*' aria-pressed='true'><span class=`"opt-label`">$(New-CategoryIcon '全部工具')<span>全部工具</span></span><span class='count'>$($catRows.Count)</span></button>"
AddLine "<button class='category-option category-option-daily' type='button' data-filter='daily' aria-pressed='false' title=`"同步窗口：$($script:PeriodData.syncFrom) 至 $($script:PeriodData.syncTo)（北京时间）`"><span class=`"opt-label`">$(New-CategoryIcon '当日周报')<span>当日周报</span></span><span class='count'>$($dailyReportRows.Count)</span></button>"
if ($newThisWeek.Count -gt 0) {
  AddLine "<button class='category-option category-option-new' type='button' data-filter='new' aria-pressed='false' title=`"Issue 创建日期：$weekStartDate 至 $($todayLocal.ToString('yyyy-MM-dd'))（北京时间）`"><span class=`"opt-label`">$(New-CategoryIcon '本周新增')<span>本周新增</span></span><span class='count'>$($newThisWeek.Count)</span></button>"
}
foreach ($g in $catGroups) { AddLine "<button class='category-option' type='button' data-filter='cat-$groupIndex' aria-pressed='false'><span class=`"opt-label`">$(New-CategoryIcon $g.Name)<span>$(& $esc $g.Name)</span></span><span class='count'>$($g.Count)</span></button>"; $groupIndex++ }
AddLine '<button class="category-option category-option-fav" type="button" data-filter="fav" aria-pressed="false"><span class="opt-label"><span class="mark-glyph">★</span><span>我的收藏</span></span><span class="count" data-mark-count="fav">0</span></button>'
AddLine '<button class="category-option category-option-unread" type="button" data-filter="unread" aria-pressed="false"><span class="opt-label"><span class="mark-glyph">○</span><span>未读</span></span><span class="count" data-mark-count="unread">0</span></button>'
AddLine '<button class="category-option category-option-read" type="button" data-filter="read" aria-pressed="false"><span class="opt-label"><span class="mark-glyph">✓</span><span>已读</span></span><span class="count" data-mark-count="read">0</span></button>'
AddLine '</aside><div class="result-main"><div class="results-toolbar"><span id="result-count" class="result-count" aria-live="polite">显示全部工具</span><div class="view-controls"><select id="sort-select" aria-label="排序方式"><option value="name">名称 A–Z</option><option value="category">按分类</option><option value="newest">投稿时间新→旧</option></select><button class="view-toggle" type="button" data-view="grid" aria-pressed="false" aria-label="卡片视图">卡片</button><button class="view-toggle" type="button" data-view="list" aria-pressed="true" aria-label="列表视图">列表</button></div></div><div id="tool-grid" class="tool-grid">'
$categoryLookup = @{}
$groupIndex = 0
foreach ($g in $catGroups) { $categoryLookup[$g.Name] = "cat-$groupIndex"; $groupIndex++ }
# 首页首屏只渲染最近 60 条；其余条目由 site.js 按页从 catalog.json 取数渲染，避免数千张正文卡片同时进 DOM。
$homepageLimit = 60
$sortedCatRows = @($catRows | Sort-Object Created -Descending)
$catalogRows = New-Object System.Collections.Generic.List[object]
$iconMap = [ordered]@{}
$dailyIconHtml = New-CategoryIcon '当日周报' 'ico-sm'
$weekIconHtml = New-CategoryIcon '本周新增' 'ico-sm'
for ($rowIndex = 0; $rowIndex -lt $sortedCatRows.Count; $rowIndex++) {
   $r = $sortedCatRows[$rowIndex]
  $categoryId = $categoryLookup[$r.Category]
  $searchText = [System.Net.WebUtility]::HtmlEncode("$($r.Name) $($r.Intro) $($r.Category) $($r.Issue)")
  $issueNum = ($r.Issue -replace '.*/issues/','')
  $dateLabel = if ($r.Created) { "投稿 $($r.Created)" } else { '投稿时间待核验' }
  $chips = foreach ($url in @($r.Links)) {
    $safeUrl = & $esc $url
    "<a class=`"source-chip`" href=`"$safeUrl`" target=`"_blank`" rel=`"noopener`">↗ $safeUrl</a>"
  }
  $linksHtml = if ($chips) { '<div class="source-links" aria-label="正文源 URL">' + ($chips -join '') + '</div>' } else { '' }
  if (-not $iconMap.Contains($categoryId)) { $iconMap[$categoryId] = New-CategoryIcon $r.Category 'ico-sm' }
  $bodyHtml = New-BodyHtml ([string]$r.Body)
  $catalogRows.Add([ordered]@{
    c = $categoryId; k = [string]$r.Category; n = [string]$r.Name; d = [string]$r.Created
    nw = [bool]$r.IsNew; dr = [bool]$r.InDailyReport
    s = "$($r.Name) $($r.Intro) $($r.Category) $($r.Issue)"
    b = $bodyHtml; l = $linksHtml; i = [string]$r.Issue; num = $issueNum; dl = $dateLabel
  })
  if ($rowIndex -lt $homepageLimit) {
    $newBadge = if ($r.InDailyReport) { "<span class=`"new-badge new-badge-daily`">$dailyIconHtml<span>当日周报</span></span>" } elseif ($r.IsNew) { "<span class=`"new-badge`">$weekIconHtml<span>本周新增</span></span>" } else { "" }
    $initialCardHtml = "<article class='tool-card' data-category='$categoryId' data-new='$(if ($r.IsNew) { 'true' } else { 'false' })' data-daily='$(if ($r.InDailyReport) { 'true' } else { 'false' })' data-name=`"$(& $esc $r.Name)`" data-created='$(& $esc $r.Created)' data-search=`"$searchText`"><div class='card-top'><span class='tool-category'>$($iconMap[$categoryId])<span>$(& $esc $r.Category)</span></span><a class='issue-link' href='$($r.Issue)' target='_blank' rel='noopener' aria-label='查看 Issue $issueNum'>ISSUE #$issueNum ↗</a></div>$newBadge<h3>$(& $esc $r.Name)</h3><div class='full-body'>$bodyHtml</div>$linksHtml<div class='card-footer'><span class='tool-date'>$dateLabel</span><a class='card-action' href='$($r.Issue)' target='_blank' rel='noopener'>查看原始投稿 ↗</a></div></article>"
    AddLine $initialCardHtml
  }
}
$catalogIndex = [ordered]@{ icons = $iconMap; dailyIcon = $dailyIconHtml; weekIcon = $weekIconHtml; rows = @($catalogRows | ForEach-Object { $_ }) }
ConvertTo-Json -InputObject $catalogIndex -Depth 6 | Set-Content (Join-Path $docs 'catalog.json') -Encoding utf8
$homepageLimitText = "</div><p class=`"homepage-limit`" id=`"homepage-limit`">首页按页浏览全部 $($catRows.Count) 条自荐投稿，每页 60 条；完整正文与历史项目也可打开 <a href=`"reports/2026-tools.html`" target=`"_blank`" rel=`"noopener`">年度完整目录 ↗</a>。</p><div class=`"empty-state`" id=`"empty-state`">没有匹配结果。清除筛选，或试试更短的关键词。</div></div></div></section>"
AddLine $homepageLimitText

# 辅助信息：归档与数据口径下沉
AddLine '<div class="support-sections"><section id="reports" class="support-section"><h2>周报归档</h2><ul class="report-list">'
foreach ($m in ($dailyMeta | Select-Object -First 8)) {
  $href = "weekly/$($m.Name).html"
  $summary = [System.Net.WebUtility]::HtmlEncode([string]$m.Summary)
  AddLine "<li><a href='$href'>$($m.Date) 周报 ↗</a><div class='sub'>$summary</div></li>"
}
AddLine '</ul></section><section class="support-section"><h2>数据与口径</h2><details class="methodology"><summary>展开来源、同步状态和统计范围</summary><ul>'
AddLine '<li>数据源为 GitHub Issues API（gh CLI 认证分页拉取 Issue 投稿帖）；统计口径仅含工具自荐投稿，窗口按 Issue 创建时间计。</li>'
AddLine "<li>当前 RSS 快照 $($items.Count) 条，覆盖 $snapMin 至 $snapMax（北京时间 UTC+8）。</li>"
AddLine "<li>$syncNote</li><li>$rateNote</li>"
AddLine '<li>仅展示 Issue 标题包含“自荐”的工具投稿；正文与标题按原文完整呈现，文章、资料、招聘、勘误和撤回项排除。</li>'
AddLine '<li>收藏 / 已读记录保存在本机浏览器 localStorage；在左侧「我的同步」填入个人 GitHub Token 可同步到私有 Gist，跨设备生效（Token 只存本机，需 gist 权限）。</li>'
AddLine '</ul></details></section></div>'
AddLine "<footer>《ruanyf/weekly》工具发现页 · 生成时间 $([datetimeoffset]::Now.ToOffset($zone).ToString('yyyy-MM-dd HH:mm:ss')) Asia/Shanghai · <a href='https://github.com/GFigting/weekly-tool-stats'>查看数据仓库 ↗</a></footer>"
AddLine '</main>'
AddLine "<script src=`"site.js?v=$cssVersion`"></script>"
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
  # RSS content:encoded is a standalone, responsive card layout. Split the rare
  # CDATA terminator safely so user-submitted text cannot close the XML section.
  $contentHtml = New-RssMobileContent $m $BaseUrl
  # XML 1.0 不允许的控制字符会让整个 feed 无法解析，统一在此剔除。
  $contentHtml = Remove-InvalidXmlChars $contentHtml
  $contentHtml = $contentHtml.Replace(']]>', ']]]]><![CDATA[>')
  AddXml '<item>'
  AddXml "<title>$(& $esc (Remove-InvalidXmlChars $m.Title))</title>"
  AddXml "<link>$link</link>"
  AddXml "<guid isPermaLink=`"false`">${BaseUrl}weekly/$($m.Name).html</guid>"
  AddXml "<pubDate>$(& $rfc822 $m.Generated)</pubDate>"
  AddXml "<description>$(& $esc (Remove-InvalidXmlChars $description))</description>"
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
