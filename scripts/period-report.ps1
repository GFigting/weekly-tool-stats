param([datetimeoffset]$AsOf = [datetimeoffset]::Now)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$zone=[timespan]::FromHours(8)
$now=$AsOf.ToOffset($zone)
$start=[datetimeoffset]::new($now.Year,$now.Month,$now.Day,0,0,0,$zone).AddDays(-(([int]$now.DayOfWeek+6)%7))
$stamp=$now.ToString('yyyy-MM-dd')
$items=@(Get-Content -Raw "$root/data/items.json" | ConvertFrom-Json)
$catalog=Import-Csv "$root/data/catalog.tsv" -Delimiter "`t"
$metadata=@(Get-Content -Raw "$root/data/issues.json" | ConvertFrom-Json)
$aliases=@{'14417'='14416';'12447'='12442';'12710'='12737';'13710'='13728'}
$week=@($items | Where-Object { $dt=[datetimeoffset]::Parse($_.utc,[Globalization.CultureInfo]::InvariantCulture); $dt -ge $start -and $dt -le $now })
$groups=$week | Where-Object { $_.issue -notin @('14058','12953','14239','14029','4944') } | Group-Object { if($aliases.ContainsKey([string]$_.issue)){$aliases[[string]$_.issue]}else{[string]$_.issue} }
$rows=@(foreach($g in $groups){
 $c=$catalog | Where-Object issue -eq $g.Name
 $m=$metadata | Where-Object number -eq ([int]$g.Name)
 $last=($g.Group | ForEach-Object {[datetimeoffset]::Parse($_.utc,[Globalization.CultureInfo]::InvariantCulture)} | Sort-Object -Descending | Select-Object -First 1).ToOffset($zone)
 [pscustomobject][ordered]@{'Issue'="https://github.com/ruanyf/weekly/issues/$($g.Name)";'工具'=if($c){$c.name}else{"待识别 #$($g.Name)"};'分类'=if($c){$c.category}else{'待分类'};'介绍'=if($c){$c.intro}else{'评论信息不足，待 Issue 正文核验'};'投稿时间（北京时间）'=if($m){([datetimeoffset]$m.created).ToOffset($zone).ToString('yyyy-MM-dd HH:mm')}else{''};'本周最后评论（北京时间）'=$last.ToString('yyyy-MM-dd HH:mm');'评论数'=$g.Count;'状态'=if($m -and $c){'已核验'}else{'待核验；不纳入正式新增数'}}
})
$rows | Export-Csv "$root/reports/$stamp-tools.csv" -Encoding utf8BOM
$pending=@($rows | Where-Object 状态 -ne '已核验')
$refresh=Get-Content -Raw "$root/data/refresh-status.json" | ConvertFrom-Json
$refreshNote=if($refresh.rateLimited){"GitHub Issue 接口本次触发限流；停止元数据请求，保留 $($refresh.cached) 条缓存。"}else{"GitHub 本次刷新 $($refresh.fetched) 条元数据，缓存 $($refresh.cached) 条。"}
$verifiedCount=@(Import-Csv "$root/reports/$($now.Year)-tools.csv").Count
$newCount=$catalog.Count-$verifiedCount
$dates=$items | ForEach-Object {[datetimeoffset]::Parse($_.utc,[Globalization.CultureInfo]::InvariantCulture)} | Sort-Object
$lines=@("# $stamp 周刊工具统计",'',"- 本周时间：$($start.ToString('yyyy-MM-dd HH:mm')) 至 $($now.ToString('yyyy-MM-dd HH:mm'))，北京时间 UTC+8。","- RSS：$($items.Count) 条评论；覆盖 $($dates[0].ToOffset($zone).ToString('yyyy-MM-dd HH:mm')) 至 $($dates[-1].ToOffset($zone).ToString('yyyy-MM-dd HH:mm'))。","- 本周评论 $($week.Count) 条；排除招聘及非工具条目、合并重复后，待审查项目线索 $($rows.Count) 个。","- 可识别名称 $(@($rows | Where-Object 分类 -ne '待分类').Count) 个；待核验 $($pending.Count) 个。未核验数不等于新增数。","- $refreshNote",'- 下表是本周有评论的项目线索，评论可能是问题反馈而非功能更新；不是全部本周投稿。',"- 已核验年度目录 $verifiedCount 项；人工目录 $($catalog.Count) 项（差额 $newCount 项待核验）。",'', '## 分类线索统计（含待核验）','','| 分类 | 数量 |','|---|---:|')
foreach($g in ($rows | Group-Object 分类 | Sort-Object Count -Descending)){$lines+="| $($g.Name) | $($g.Count) |"}
$lines+=@('','## 项目明细','','| 工具 | 分类 | 介绍 | 投稿时间 | 最后评论 | 状态 |','|---|---|---|---|---|---|')
foreach($r in ($rows | Sort-Object '本周最后评论（北京时间）' -Descending)){$lines+="| [$($r.工具)]($($r.Issue)) | $($r.分类) | $($r.介绍) | $($r.'投稿时间（北京时间）') | $($r.'本周最后评论（北京时间）') | $($r.状态) |"}
$lines | Set-Content "$root/reports/$stamp-tools.md" -Encoding utf8
$rows | ConvertTo-Json -Depth 4 | Set-Content "$root/data/pending-review.json" -Encoding utf8
"WEEK_COMMENTS=$($week.Count) PROJECT_LEADS=$($rows.Count) IDENTIFIED=$(@($rows | Where-Object 分类 -ne '待分类').Count) PENDING=$($pending.Count)"
$rows | Group-Object 分类 | Select-Object Name,Count | Format-Table
