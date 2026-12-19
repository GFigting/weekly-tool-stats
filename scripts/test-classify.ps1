$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'classify.ps1')
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
$expected = @{
  13803='AI 与 Agent'; 14034='开发与前端工程'; 14122='媒体与下载'
  14429='财务与数据分析'; 14665='开发与前端工程'; 14701='系统与服务器'
  14928='求职与职场'; 15249='系统与服务器'; 9010='AI 与 Agent'
  13991='翻译与语言'; 14211='AI 与 Agent'
}
$issues = Get-Content -Raw (Join-Path (Split-Path $PSScriptRoot -Parent) 'data/issues.json') | ConvertFrom-Json
foreach ($number in $expected.Keys) {
  $issue = $issues | Where-Object { [int]$_.number -eq $number } | Select-Object -First 1
  $actual = Get-CategoryFromTwoSignals $issue.title $issue.body
  Assert ($actual.Category -eq $expected[$number]) "Issue #$number expected $($expected[$number]), got $($actual.Category)"
}
Assert ((Get-TextSignalScore 'GPUI build GitHalo mail domain https://github.com/cli/wiki' '设计与内容制作') -eq 0) 'UI substring matched'
Assert ((Get-TextSignalScore 'mail domain https://github.com/agent/ai' 'AI 与 Agent') -eq 0) 'AI substring or URL matched'
Assert ($null -eq (Get-CategoryFromTwoSignals '简历生成器与图片编辑器' '提供简历生成和图片编辑功能')) 'Real purpose conflict classified'
Assert ($null -eq (Get-CategoryFromTwoSignals '简历制作' '只有 Android 平台信息')) 'Single-sided purpose classified'
Assert ((Get-CategoryFromTwoSignals '浏览器本地简历制作工具' '支持浏览器中的简历制作和 ATS 检测').Category -eq '求职与职场') 'Platform overrode purpose'
'PASS: nine real issues, substring/URL noise, real conflicts and double-signal guard'
