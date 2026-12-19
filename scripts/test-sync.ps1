$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'classify.ps1')
function Assert($condition, [string]$message) {
  if (-not $condition) { throw $message }
}
Assert ((Get-CategoryFromTwoSignals 'AI Agent' 'LLM Agent').Category -eq 'AI 与 Agent') 'Unique dual signal failed'
Assert ($null -eq (Get-CategoryFromTwoSignals 'AI Agent' '无关键词')) 'Single signal classified'
# AI 与产品形态同分时让产品形态胜出，属于消歧而非冲突。
Assert ((Get-CategoryFromTwoSignals 'AI 下载' 'Agent 下载').Category -eq '媒体与下载') 'AI tie-break failed'

# 隔离副本：不访问网络，不修改真实数据；夹具目录由 *.tmp 排除提交。
$fixture = Join-Path (Split-Path $PSScriptRoot -Parent) (([guid]::NewGuid().ToString()) + '.tmp')
New-Item -ItemType Directory "$fixture/scripts", "$fixture/data" -Force | Out-Null
foreach ($name in @('fetch.ps1','issues.ps1','run-all.ps1')) {
  Copy-Item (Join-Path $PSScriptRoot $name) "$fixture/scripts/$name"
}
foreach ($name in @('gen-report.ps1','period-report.ps1','gen-site.ps1')) {
  Set-Content "$fixture/scripts/$name" "'FIXTURE_REPORT'"
}
$checkpoint = [datetimeoffset]::UtcNow.AddHours(-2).ToString('o')
@{ lastSyncAtUtc=$checkpoint } | ConvertTo-Json | Set-Content "$fixture/data/run-log.json"
Set-Content "$fixture/data/catalog.tsv" "issue`tcategory`tname`tintro`n1`tAI 与 Agent`tFixture`tFixture"
Set-Content "$fixture/data/items.json" '[]'
Set-Content "$fixture/data/issues.json" '[{"number":"1","title":"old","body":""}]'
$hashBefore = (Get-FileHash "$fixture/data/issues.json").Hash
function Invoke-WebRequest {
  $date = ([datetimeoffset]$checkpoint).AddHours(1).ToString('r', [Globalization.CultureInfo]::InvariantCulture)
  @{ Content="<rss xmlns:dc='http://purl.org/dc/elements/1.1/'><channel><item><link>https://github.com/ruanyf/weekly/issues/1</link><pubDate>$date</pubDate><dc:creator>fixture</dc:creator><description>fixture</description></item></channel></rss>" }
}
$global:FixtureGhMode = 'request-failure'
function gh {
  if ($args[0] -eq 'auth') {
    $global:LASTEXITCODE = $(if ($global:FixtureGhMode -eq 'auth-failure') { 1 } else { 0 })
  } elseif ($global:FixtureGhMode -eq 'request-failure') {
    $global:LASTEXITCODE = 1
    'HTTP 429 rate limit'
  } else {
    $global:LASTEXITCODE = 0
    '{"title":"AI Agent","body":"LLM Agent","state":"open","created_at":"2026-12-01T00:00:00Z","comments":1,"labels":[]}'
  }
}
foreach ($mode in @('request-failure','auth-failure','success')) {
  $global:FixtureGhMode = $mode
  & "$fixture/scripts/run-all.ps1"
  $log = Get-Content -Raw "$fixture/data/run-log.json" | ConvertFrom-Json -DateKind String
  $status = Get-Content -Raw "$fixture/data/refresh-status.json" | ConvertFrom-Json
  Assert ($log.totalComments -eq 1) 'Retry duplicated comments'
  if ($mode -eq 'success') {
    Assert $status.success 'Success not recorded'
    Assert ($log.lastSyncAtUtc -eq $log.windowToUtc -and -not $log.checkpointHeld) 'Checkpoint not committed'
    Assert ($log.windowFromUtc -eq $checkpoint) 'Fractional checkpoint changed'
    Assert ($status.missingAfter -eq 0) 'Metadata still missing'
  } else {
    Assert (-not $status.success -and $log.checkpointHeld) 'Failure not held'
    Assert ($log.lastSyncAtUtc -eq $checkpoint) 'Failure advanced checkpoint'
    Assert ((Get-FileHash "$fixture/data/issues.json").Hash -eq $hashBefore) 'Failure changed cache'
    if ($mode -eq 'request-failure') { Assert $status.rateLimited 'Rate limit not recorded' }
  }
}
Remove-Item -LiteralPath $fixture -Recurse -Force
'PASS: classification, auth/request failure, cache retention, checkpoint precision and commit'
