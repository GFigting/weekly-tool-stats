$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$feedItems = Get-Content -Raw (Join-Path $data 'items.json') | ConvertFrom-Json
$aliasMap = @{ '14417' = '14416'; '12447' = '12442'; '12710' = '12737'; '13710' = '13728' }
$numbers = @(
  @($catalog | ForEach-Object { if ($aliasMap.ContainsKey([string]$_.issue)) { $aliasMap[[string]$_.issue] } else { $_.issue } }) +
  @($feedItems | Where-Object issue | ForEach-Object { if ($aliasMap.ContainsKey([string]$_.issue)) { $aliasMap[[string]$_.issue] } else { $_.issue } }) |
  Sort-Object -Unique
)

$cachePath = Join-Path $data 'issues.json'
$cache = @{}
if (Test-Path $cachePath) {
  foreach ($entry in (Get-Content -Raw $cachePath | ConvertFrom-Json)) {
    if ($entry.number) { $cache[[int]$entry.number] = $entry }
  }
}
function Test-CompleteIssue($entry) {
  return ($entry -and "$($entry.title)".Trim() -and "$($entry.body)".Trim())
}
$useGh = $false
$failureReason = ''
try {
  gh auth status *> $null
  $useGh = $LASTEXITCODE -eq 0
} catch { $failureReason = $_.Exception.Message }
if (-not $useGh) { $failureReason = 'gh authentication unavailable' }
$missing = @($numbers | Where-Object { -not (Test-CompleteIssue $cache[[int]$_]) })
$staged = @{}
$rateLimited = $false
$ghFailures = 0
if ($useGh) {
  foreach ($n in $missing) {
    try {
      $response = @(gh api "repos/ruanyf/weekly/issues/$n" 2>&1)
      $exitCode = $LASTEXITCODE
      $json = ($response | ForEach-Object { "$_" }) -join "`n"
      if ($exitCode -ne 0) { throw $json }
      $i = $json | ConvertFrom-Json
      if (-not (Test-CompleteIssue $i)) { throw "Issue #$n missing title/body" }
      $staged[[int]$n] = [pscustomobject]@{
        number = "$n"
        title = $i.title
        state = $i.state
        labels = (($i.labels | ForEach-Object { $_.name }) -join ',')
        created = $i.created_at
        comments = $i.comments
        body = [string]$i.body
      }
    } catch {
      $ghFailures++
      $failureReason = "Issue #${n}: $($_.Exception.Message)"
      $rateLimited = $failureReason -match '403|429|rate.?limit'
      Write-Warning $failureReason
      break
    }
  }
}
# 全轮成功后才替换缓存；失败不落盘部分结果，也不丢弃旧的不完整记录。
$success = $useGh -and $ghFailures -eq 0 -and $staged.Count -eq $missing.Count
if ($success) {
  foreach ($key in $staged.Keys) { $cache[$key] = $staged[$key] }
  if ($cache.Count -gt 0 -and $staged.Count -gt 0) {
    @($cache.Values | Sort-Object { [int]$_.number }) | ConvertTo-Json -Depth 5 | Set-Content "$cachePath.tmp" -Encoding utf8
    Move-Item -LiteralPath "$cachePath.tmp" -Destination $cachePath -Force
  }
}
$missingAfter = @($numbers | Where-Object { -not (Test-CompleteIssue $cache[[int]$_]) })
[pscustomobject]@{
  fetched = $(if ($success) { $staged.Count } else { 0 })
  requested = $numbers.Count
  cached = $cache.Count
  missing = $missing.Count
  missingAfter = $missingAfter.Count
  ghMode = $useGh
  ghFailures = $ghFailures
  rateLimited = $rateLimited
  success = $success
  failureReason = $failureReason
  generatedAt = [datetimeoffset]::Now.ToString('o')
} | ConvertTo-Json | Set-Content (Join-Path $data 'refresh-status.json') -Encoding utf8
Write-Output ("FETCHED={0} / {1}; CACHE={2}; MISSING_BEFORE={3}; MISSING_AFTER={4}; GH={5}; RATE_LIMITED={6}; SUCCESS={7}" -f $(if ($success) { $staged.Count } else { 0 }), $numbers.Count, $cache.Count, $missing.Count, $missingAfter.Count, $useGh, $rateLimited, $success)
