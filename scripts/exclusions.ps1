# 排除口径：周报与站点共用，避免「周报排除、站点又当待分类」的口径漂移。
# 保留周报已有的排除项；历史未注明原因的记录如实标记，不补造核验结论。

$script:JobIssues = @('14058', '12953')

$script:ExcludedIssues = [ordered]@{
  '14239' = '周刊事实错误指正，非工具投稿'
  '14029' = '沿用周报历史排除清单（短剧客户端）；原始排除原因未记录'
  '4944'  = '空正文，无项目信息'
  '14686' = '沿用周报历史排除清单（AI 编程插件）；原始排除原因未记录'
  '5965'  = '沿用周报历史排除清单（地址生成器）；原始排除原因未记录'
  '14820' = '资源推荐（公益影像档案馆），非工具项目'
}

function Test-ExcludedIssue {
  param([string]$Number)
  return ($Number -in $script:JobIssues) -or $script:ExcludedIssues.Contains($Number)
}
