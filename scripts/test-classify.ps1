$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'classify.ps1')
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
$expected = @{
  13803='AI 与 Agent'; 14034='开发与前端工程'; 14122='媒体与下载'
  14429='财务与数据分析'; 14665='开发与前端工程'; 14701='系统与服务器'
  14928='求职与职场'; 15249='系统与服务器'; 9010='媒体与下载'
  13991='翻译与语言'; 14211='AI 与 Agent'
}
$issues = Get-Content -Raw (Join-Path (Split-Path $PSScriptRoot -Parent) 'data/issues.json') | ConvertFrom-Json
foreach ($number in $expected.Keys) {
  $issue = $issues | Where-Object { [int]$_.number -eq $number } | Select-Object -First 1
  $actual = Get-CategoryFromTitle $issue.title
  Assert ($actual.Category -eq $expected[$number]) "Issue #$number expected $($expected[$number]), got $($actual.Category)"
}
Assert ((Get-TextSignalScore 'GPUI build GitHalo mail domain https://github.com/cli/wiki' '设计与内容制作') -eq 0) 'UI substring matched'
Assert ((Get-TextSignalScore 'mail domain https://github.com/agent/ai' 'AI 与 Agent') -eq 0) 'AI substring or URL matched'
Assert ($null -eq (Get-CategoryFromTitle '简历与图片')) 'Real title purpose conflict classified'
Assert ((Get-CategoryFromTitle '简历制作').Category -eq '求职与职场') 'Title-only purpose not classified'
Assert ((Get-CategoryFromTitle '浏览器本地简历制作工具').Category -eq '求职与职场') 'Platform overrode purpose'
Assert ($null -eq (Get-CategoryFromTitle 'Windows macOS Android Rust')) 'Platform-only title classified'
Assert ($null -eq (Get-CategoryFromTitle '无用途描述')) 'No-purpose title classified'
Assert ((Get-CategoryFromTitle '简历制作').Basis -eq '标题') 'Title basis missing'
Assert (-not (Get-Command Get-CategoryFromTitle).Parameters.ContainsKey('Body')) 'Body still participates in classification'
$priority = Get-CategoryByPriority '【自荐】简历制作' '音乐播放器'
Assert ($priority.Category -eq '求职与职场' -and $priority.Basis -eq '标题') 'Body overrode clear title'
$fallback = Get-CategoryByPriority '【自荐】Example' '简历制作'
Assert ($fallback.Category -eq '求职与职场' -and $fallback.Basis -eq '正文兜底') 'Body fallback failed'
$conflictFallback = Get-CategoryByPriority '【自荐】简历与图片' '音乐播放器'
Assert ($conflictFallback.Category -eq '媒体与下载' -and $conflictFallback.Basis -eq '正文兜底') 'Title conflict fallback failed'
Assert ($null -eq (Get-CategoryByPriority '工具推荐' '自荐：简历制作')) 'Body-only self intro accepted'
Assert ($null -eq (Get-CategoryByPriority '【自荐】Example' '无用途描述')) 'Unclear title and body classified'
'PASS: real issues, title priority, body fallback, conflicts and title self-intro guard'
