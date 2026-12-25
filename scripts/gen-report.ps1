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
$esc = { param($v) [System.Net.WebUtility]::HtmlEncode([string]$v) }
. (Join-Path $PSScriptRoot 'post-content.ps1')
. (Join-Path $PSScriptRoot 'icons.ps1')
. (Join-Path $PSScriptRoot 'classify.ps1')
. (Join-Path $PSScriptRoot 'exclusions.ps1')

$metaByNumber = @{}
foreach ($i in $issues) { if ($i.number) { $metaByNumber[[string]$i.number] = $i } }

# ── 当年已缓存的工具自荐 Issue，目录只用于人工分类。
$catalogMap = @{}
foreach ($c in $catalog) { $catalogMap[[string]$c.issue] = $c }
$rows = @(foreach ($iss in $issues) {
    $c = $catalogMap[[string]$iss.number]
    if (-not $iss) { continue }
    if (-not (Test-SelfIntroIssueTitle ([string]$iss.title))) { continue }
    if (Test-ExcludedIssue ([string]$iss.number)) { continue }
    if (Test-NonToolSubmission ([string]$iss.title)) { continue }
    $created = ([datetimeoffset]$iss.created).ToOffset($zone)
    if ($created.Year -ne $Year) { continue }

    $aliases = @([string]$iss.number)
    switch ([string]$iss.number) {
        '12442' { $aliases += '12447' }
        '12737' { $aliases += '12710' }
        '13728' { $aliases += '13710' }
    }
    $comments = @($items | Where-Object { $_.issue -in $aliases })
    $last = $comments | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } |
              Sort-Object -Descending | Select-Object -First 1

    # 完整正文与全部外链：Issue 正文 + 评论正文。
    $allText = (($comments | ForEach-Object { [string]$_.text }) -join "`n")
    $bodyFull = if ($iss.body) { [string]$iss.body } else { '' }
    if (-not $bodyFull) { $bodyFull = [string]$c.intro }
    if (-not $bodyFull) { $bodyFull = ($comments | Select-Object -First 1).text }
    $allLinks = Get-ExtractedLinks "$bodyFull`n$allText"

    $auto = Get-CategoryFromTwoSignals -Title ([string]$iss.title) -Body ([string]$iss.body)
    [pscustomobject][ordered]@{
        '分类'    = if ($c) { $c.category } elseif ($auto) { $auto.Category } else { '待人工复核' }
        '工具'    = if ($iss.title) { [string]$iss.title } else { $c.name }
        'Issue标题' = if ($iss.title) { [string]$iss.title } else { $c.name }
        '正文'    = $bodyFull
        '介绍'    = if ($bodyFull) { (($bodyFull -replace '<[^>]+>', ' ') -replace '\s+', ' ').Trim() } else { '' }
        '链接'    = $allLinks
        'Issue'   = "https://github.com/ruanyf/weekly/issues/$($iss.number)"
        '投稿时间（北京时间）' = $created.ToString('yyyy-MM-dd HH:mm')
        'lastComment' = if ($last) { $last.ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '' }
        'commentCount' = $comments.Count
    }
})
$rows = $rows | Sort-Object '分类', 'lastComment' -Descending

$allDates = @($items | ForEach-Object { [datetimeoffset]::Parse($_.utc, [Globalization.CultureInfo]::InvariantCulture) } | Sort-Object)
$min = if ($allDates.Count -gt 0) { $allDates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '无评论数据' }
$max = if ($allDates.Count -gt 0) { $allDates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm') } else { '无评论数据' }
$groups = $rows | Group-Object '分类' | Sort-Object Count -Descending

function New-YearCard($r) {
    $safeName = & $esc $r.工具
    $safeCat = & $esc $r.'分类'
    $issueNum = ($r.Issue -replace '.*/issues/','')
    $bodyHtml = New-BodyHtml ([string]$r.'正文')
    $linksHtml = ''
    if ($r.'链接' -and @($r.'链接').Count -gt 0) {
        $chips = foreach ($u in @($r.'链接')) {
            $host_ = try { ([uri]$u).Host } catch { $u }
            $safeU = & $esc $u
            $safeHost = & $esc $host_
            "<a class=`"link-chip`" href=`"$safeU`" target=`"_blank`" rel=`"noopener`" title=`"$safeU`">↗ $safeHost</a>"
        }
        $linksHtml = "<div class=`"card-links`"><span class=`"links-label`">源项目链接（$(@($r.'链接').Count)）</span><div class=`"chip-row`">$chips</div></div>"
    }
    return "<article class=`"tool-card`" data-cat=`"$safeCat`" data-issue=`"$issueNum`" data-created=`"$(& $esc $r.'投稿时间（北京时间）')`"><div class=`"card-head`"><span class=`"cat-badge`">$(New-CategoryIcon $r.'分类' 'ico-sm')$safeCat</span></div><h3 class=`"card-title`"><a href=`"$($r.Issue)`" target=`"_blank`" rel=`"noopener`">$(& $esc $r.Issue标题)</a></h3><div class=`"card-meta`"><a class=`"issue-ref`" href=`"$($r.Issue)`" target=`"_blank`" rel=`"noopener`">Issue #$issueNum ↗</a><span>投稿 $(& $esc $r.'投稿时间（北京时间）')</span><span>最后评论 $(& $esc $r.lastComment)</span><span>评论 $($r.commentCount)</span></div><div class=`"card-body`">$bodyHtml</div>$linksHtml</article>"
}

$pillHtml = foreach ($g in $groups) {
    $safeG = & $esc $g.Name
    "<button type=`"button`" class=`"pill`" data-cat=`"$safeG`" aria-pressed=`"false`">$(New-CategoryIcon $g.Name 'ico-sm')$safeG <b>$($g.Count)</b></button>"
}
$cardsHtml = foreach ($r in $rows) { New-YearCard $r }

$html = @()
$html += '<!doctype html>'
$html += '<html lang="zh-CN"><head><meta charset="utf-8">'
$html += '<meta name="viewport" content="width=device-width,initial-scale=1">'
$html += "<title>《 ruanyf/weekly 》$Year 年工具自荐目录（完整版）</title>"
$html += @'
<style>
:root{--ink:#182a3d;--body:#3d4e60;--muted:#68788a;--line:#dbe3ea;--navy:#10243a;--teal:#0f7a72;--teal-bg:#e6f3f0;--canvas:#f3f6f5;--card:#fff}
*{box-sizing:border-box}
body{margin:0;background:var(--canvas);color:var(--ink);font:15px/1.7 system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif}
a{color:var(--teal);text-decoration:none;overflow-wrap:anywhere}
a:hover{text-decoration:underline}
.page-head{background:var(--navy);color:#f4f7f9;padding:30px 22px 26px}
.page-head .wrap{max-width:1180px;margin:0 auto}
.kicker{font-size:11px;letter-spacing:.14em;text-transform:uppercase;color:var(--accent,#d7fa70);font-weight:800}
.page-head h1{font-size:clamp(24px,4vw,34px);margin:8px 0 10px;letter-spacing:-.02em;line-height:1.2}
.range{font-size:13px;color:#b9c6d2}
main.wrap{max-width:1180px;margin:0 auto;padding:20px 22px 44px}
.stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin:18px 0 6px}
.stat{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:12px 14px}
.stat strong{display:block;font-size:11px;color:var(--muted);font-weight:600;letter-spacing:.04em}
.stat .v{font-size:22px;font-weight:800;color:var(--navy)}
.note{background:#eef4f0;border:1px solid #d8e5dc;border-radius:12px;padding:12px 16px;font-size:13px;color:#42565c;margin:14px 0}
.note ul{margin:6px 0 0;padding-left:20px}.note li{margin:3px 0}
h2{font-size:21px;margin:34px 0 12px;letter-spacing:-.02em}
.toolbar{position:sticky;top:0;z-index:9;background:var(--canvas);padding:12px 0 10px;border-bottom:1px solid var(--line)}
.search-row{display:flex;align-items:center;gap:10px;background:var(--card);border:1px solid #c9d5dd;border-radius:11px;padding:4px 6px 4px 14px;box-shadow:0 4px 18px rgba(16,36,58,.05)}
.search-row:focus-within{border-color:var(--teal);outline:3px solid #bfe2da}
.search-row input{flex:1;min-width:0;border:0;outline:0;background:transparent;padding:9px 0;font-size:15px}
.pill-row{display:flex;flex-wrap:wrap;gap:7px;margin-top:10px;align-items:center}
.pill{display:inline-flex;align-items:center;gap:5px;border:1px solid var(--line);background:var(--card);color:var(--teal);border-radius:999px;padding:5px 11px;font-size:12px;cursor:pointer;font-weight:600}
.pill b{color:var(--muted);font-weight:700}
.pill[aria-pressed="true"]{background:var(--navy);border-color:var(--navy);color:#fff}
.pill[aria-pressed="true"] b{color:#d7fa70}
.result-count{font-size:12px;color:var(--muted);margin-left:auto}
.cards{display:grid;grid-template-columns:1fr;gap:14px}
.tool-card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:16px 18px 14px;box-shadow:0 2px 10px rgba(16,36,58,.03);transition:box-shadow .15s ease,border-color .15s ease}
.tool-card:hover{border-color:#b8cbc6;box-shadow:0 10px 26px rgba(16,36,58,.08)}
.card-head{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.cat-badge{display:inline-flex;align-items:center;gap:5px;background:var(--teal-bg);color:var(--teal);font-size:12px;font-weight:750;border-radius:7px;padding:4px 9px}
.card-title{font-size:19px;line-height:1.35;margin:12px 0 4px;letter-spacing:-.015em}
.card-title a{color:var(--navy)}.card-title a:hover{color:var(--teal)}
.card-meta{display:flex;flex-wrap:wrap;gap:6px 16px;font-size:12px;color:var(--muted);margin:0 0 12px}
.card-meta .issue-ref{font-weight:700}
.card-body{font-size:14px;line-height:1.75;color:var(--body);border-top:1px dashed var(--line);padding-top:12px;overflow-wrap:anywhere;word-break:break-word}.body-rich{white-space:pre-wrap}.body-rich strong{color:var(--ink);font-weight:750}.body-rich code{display:inline-block;padding:1px 5px;border:1px solid var(--line);border-radius:5px;background:#f1f5f7;color:#536475;font:12px/1.5 ui-monospace,SFMono-Regular,Consolas,monospace}.body-rich a{color:var(--teal);text-decoration:underline;text-underline-offset:2px}.body-heading{display:block;margin:12px 0 4px;color:var(--ink);font-weight:750}.body-bullet{color:var(--teal);font-weight:800}.body-rich img.body-image{display:block;max-width:100%;height:auto;margin:10px 0;border:1px solid var(--line);border-radius:8px;background:#f7f9fa}
.card-body:empty{display:none}
.card-links{margin-top:12px}
.links-label{font-size:11px;color:var(--muted);font-weight:700;letter-spacing:.04em;display:block;margin-bottom:6px}
.chip-row{display:flex;flex-wrap:wrap;gap:7px}
.link-chip{display:inline-flex;align-items:center;gap:4px;background:var(--teal-bg);border:1px solid #c8e2dc;color:var(--teal);border-radius:8px;padding:5px 10px;font-size:12px;font-weight:650}
.link-chip:hover{background:#d8eee9;text-decoration:none;border-color:var(--teal)}
.gen-time{text-align:center;color:var(--muted);font-size:12px;margin-top:26px}
.ico{width:14px;height:14px;flex:0 0 auto;stroke:currentColor;stroke-width:1.8;fill:none;stroke-linecap:round;stroke-linejoin:round}
.ico-sm{width:12px;height:12px;stroke-width:2}
@media (max-width:640px){.page-head{padding:22px 16px 20px}main.wrap{padding:16px 14px 36px}.card-title{font-size:17px}.stats{grid-template-columns:repeat(2,minmax(0,1fr))}}
</style></head><body>
'@
$html += "<header class=`"page-head`"><div class=`"wrap`"><div class=`"kicker`">RUANYF WEEKLY · 年度工具目录</div><h1>$Year 年工具自荐目录（完整版）</h1><div class=`"range`">人工目录 $($rows.Count) 项 · 分类 $($groups.Count) 个 · 评论快照覆盖 $min 至 $max（北京时间 UTC+8）</div></div></header>"
$html += '<main class="wrap">'
$html += '<section class="stats" aria-label="年度统计">'
$html += "<div class=`"stat`"><strong>目录条目</strong><span class=`"v`">$($rows.Count)</span><span class=`"s`">项 · 已人工核实</span></div>"
$html += "<div class=`"stat`"><strong>分类</strong><span class=`"v`">$($groups.Count)</span><span class=`"s`">个</span></div>"
$html += "<div class=`"stat`"><strong>评论快照</strong><span class=`"v`">$($items.Count)</span><span class=`"s`">条 · GitHub API 分页</span></div>"
$html += '</section>'
$html += "<section class=`"note`"><ul><li>来源：GitHub Issues Comments API（gh CLI 认证分页拉取，按 updated_at ≥ 检查点过滤，无 100 条容量上限）。</li><li>口径：人工目录已核实条目；投稿时间是 Issue 创建时间，不是软件首发时间；最后评论时间只反映当前快照；重复 Issue 已合并；排除招聘帖、周刊勘误、撤回项和跨年旧帖。</li><li>每张卡片展示 Issue 完整标题与正文；正文与评论中的源项目 URL 已拆分为外链，点击在新标签页打开。</li></ul></section>"
$html += '<h2>项目目录</h2>'
$html += '<div class="toolbar"><div class="search-row"><svg class="ico ico-sm" viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7.5"/><line x1="21" y1="21" x2="16.3" y2="16.3"/></svg><input id="q" type="search" placeholder="搜索标题、正文、链接或 Issue 编号…" aria-label="搜索项目" autocomplete="off"><button id="clear" type="button" style="border:0;background:#eef2f5;border-radius:8px;padding:8px 12px;cursor:pointer;font-size:12px" disabled>清除</button></div><div class="pill-row"><button type="button" class="pill" data-cat="*" aria-pressed="true">全部 <b>' + $rows.Count + '</b></button>' + (@($pillHtml) -join '') + '<span class="result-count" id="count" aria-live="polite"></span></div></div>'
$html += '<div class="cards" id="cards">'
$html += @($cardsHtml)
$html += '</div><p id="empty" style="display:none;color:var(--muted);font-size:13px;margin:14px 2px">没有匹配结果。清除搜索或切换分类试试。</p>'
$html += '<p class="gen-time">生成时间：' + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ' Asia/Shanghai</p>'
$html += '</main>'
$html += @'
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
$html += '</body></html>'

$htmlPath = Join-Path $reports "$Year-tools.html"
($html -join "`n") | Set-Content -Path $htmlPath -Encoding utf8
Write-Output ("HTML 報告已生成：$htmlPath (共 $($rows.Count) 个项目，$($groups.Count) 个分类)")
