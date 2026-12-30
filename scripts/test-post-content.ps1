$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'post-content.ps1')
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
Assert (Test-SelfIntroIssueTitle '【工具自荐】项目') 'Self introduction missing'
Assert (-not (Test-SelfIntroIssueTitle '【工具推荐】项目')) 'Recommendation incorrectly accepted'
Assert (-not (Test-SelfIntroIssueTitle '【文章自荐】文章')) 'Article incorrectly accepted'
$body = "完整正文 **保留标记**`n<script>alert(1)</script>"
$html = New-BodyHtml $body
Assert ($html -match '&lt;script&gt;alert\(1\)&lt;/script&gt;') 'Original body text missing'
Assert ($html -match '<strong>保留标记</strong>') 'Markdown emphasis not rendered'
Assert ($html -notmatch '<script>') 'Submission HTML executed'
$imgHtml = New-BodyHtml '<img width="760" alt="截图" src="https://example.com/a.png" />'
Assert ($imgHtml -match '<img class="body-image" src="https://example.com/a.png"') 'HTML img not rendered'
$mdHtml = New-BodyHtml '文字 ![截图](https://example.com/b.png)'
Assert ($mdHtml -match '<img class="body-image" src="https://example.com/b.png"') 'Markdown image not rendered'
Assert ((Get-ExtractedLinks '看 <img src="https://example.com/a.png" /> 和 ![x](https://example.com/b.png) 以及 https://example.com/project').Count -eq 1) 'Image URL not excluded from links'
$urls = Get-ExtractedLinks '[源项目](https://example.com/repo_(one)) https://github.com/user/repo(MIT License) https://example.com/?a=1&b=2 https://github.com/ruanyf/weekly/issues/1'
Assert ($urls.Contains('https://example.com/repo_(one)')) 'Balanced URL truncated'
Assert ($urls.Contains('https://github.com/user/repo')) 'Explanation suffix not removed'
Assert ($urls.Contains('https://example.com/?a=1&b=2')) 'Query parameters lost'
Assert (-not ($urls -match 'ruanyf/weekly/issues')) 'Weekly issue not excluded'
$root = Split-Path -Parent $PSScriptRoot
$items = @(Get-Content -Raw "$root/data/items.json" | ConvertFrom-Json)
Assert ($items.Count -eq @($items.issue | Sort-Object -Unique).Count) 'Issue snapshot duplicated'
$cache = @(Get-Content -Raw "$root/data/issues.json" | ConvertFrom-Json)
$lookup = @{}; foreach ($i in $cache) { $lookup[[string]$i.number] = $i }
$period = Get-Content -Raw "$root/data/period-current.json" | ConvertFrom-Json
. (Join-Path $PSScriptRoot 'classify.ps1')
foreach ($r in @($period.rows)) {
    Assert (Test-SelfIntroIssueTitle $r.Issue标题) "Non self introduction row: $($r.Issue)"
    $number = $r.Issue -replace '.*/',''
    Assert ($r.Issue标题 -ceq $lookup[$number].title) "Title truncated: $number"
    Assert ($r.正文 -ceq $lookup[$number].body) "Body truncated: $number"
    $titleResult = Get-CategoryFromTitle $r.Issue标题
    if ($titleResult -and $r.分类依据 -ne '目录') {
        Assert ($r.分类依据 -eq '标题' -and $r.分类 -eq $titleResult.Category) "Body overrode title: $number"
    }
}
$siteCatalog = Get-Content -Raw "$root/docs/catalog.json" | ConvertFrom-Json
foreach ($row in $siteCatalog.rows) { Assert (Test-SelfIntroIssueTitle $row.n) "Non self introduction catalog row: $($row.i)" }
$dailyRows = @($siteCatalog.rows | Where-Object dr)
Assert ($dailyRows.Count -eq $period.counts.projects) 'Daily report filter count mismatch'
foreach ($row in $dailyRows) { Assert ($row.i -in $period.rows.Issue) 'Daily report filter contains extra Issue' }
Assert (-not $period.PSObject.Properties['today']) 'Today dataset still present'
[xml]$rss = Get-Content -Raw "$root/docs/feed.xml"
Assert (@($rss.rss.channel.item).Count -gt 0) 'RSS missing items'
$page = Get-Content -Raw "$root/docs/index.html"
Assert ($page.Contains('view="list"')) 'Default view is not list'
Assert ($page -notmatch 'line-clamp') 'Body line clamp present'
Assert ($page.Contains('target="_blank"')) 'External target missing'
Assert ($page.Contains("data-filter='daily'")) 'Daily report filter missing'
Assert (-not $page.Contains("data-filter='today'")) 'Today filter still present'
$dailyReport = Get-Content -Raw "$root/reports/$($period.stamp)-tools.html"
Assert (-not $dailyReport.Contains('class="today-band"')) 'Today section still present'
'PASS: self-intro filtering, exact title/body, URL extraction, unique Issues, RSS XML, default list'
