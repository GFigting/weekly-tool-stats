# 排除口径：周报与站点共用，避免「周报排除、站点又当待分类」的口径漂移。
# 保留周报已有的排除项；历史未注明原因的记录如实标记，不补造核验结论。

$script:JobIssues = @('14058', '12953')

$script:ExcludedIssues = [ordered]@{
  '14239' = '周刊事实错误指正，非工具投稿'
  '15574' = '技术文章（WebGPU 性能判断实践），演示页只是文章配图，非工具项目'
  '14029' = '沿用周报历史排除清单（短剧客户端）；原始排除原因未记录'
  '4944'  = '空正文，无项目信息'
  '14686' = '沿用周报历史排除清单（AI 编程插件）；原始排除原因未记录'
  '5965'  = '沿用周报历史排除清单（地址生成器）；原始排除原因未记录'
  '14820' = '资源推荐（公益影像档案馆），非工具项目'
}

# 非工具投稿：作者自己在标题里标了「文章 / 资料」，产出是可读内容而不是可用的软件。
# 这类条目即使正文里出现「游戏」「渲染」等技术词，也不该进入工具分类统计，
# 否则一篇文章会因为写了「3D 游戏」被算成一个游戏项目。
# 「周刊问题」是读者对已刊内容的勘误反馈，同样不是工具投稿。
# 「资源自荐」不在此列：其中既有可用的筛选站，也有纯内容，逐条由分类器判断。
$script:NonToolSubmissionPattern = '【文章自荐】|【资料投稿】|\[文章自荐\]|\[资料投稿\]|【周刊问题】|\[周刊问题\]'

function Test-ExcludedIssue {
  param([string]$Number)
  return ($Number -in $script:JobIssues) -or $script:ExcludedIssues.Contains($Number)
}

function Test-NonToolSubmission {
  param([string]$Title)
  if (-not $Title) { return $false }
  return [regex]::IsMatch($Title, $script:NonToolSubmissionPattern)
}
