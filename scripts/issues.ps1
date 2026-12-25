$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$itemsPath = Join-Path $data 'items.json'
$feedItems = @(Get-Content -Raw -Encoding utf8 $itemsPath | ConvertFrom-Json)
$aliasMap = @{ '14417' = '14416'; '12447' = '12442'; '12710' = '12737'; '13710' = '13728' }
$numbers = @(
  @($catalog | ForEach-Object { if ($aliasMap.ContainsKey([string]$_.issue)) { $aliasMap[[string]$_.issue] } else { $_.issue } }) +
  @($feedItems | Where-Object issue | ForEach-Object { if ($aliasMap.ContainsKey([string]$_.issue)) { $aliasMap[[string]$_.issue] } else { $_.issue } }) |
  Sort-Object -Unique
)

$cachePath = Join-Path $data 'issues.json'
$cache = @{}
if (Test-Path -LiteralPath $cachePath) {
  foreach ($entry in (Get-Content -Raw -Encoding utf8 $cachePath | ConvertFrom-Json)) {
    if ($entry.number) { $cache[[int]$entry.number] = $entry }
  }
}
function Test-CompleteIssue($entry) {
  if ($null -eq $entry) { return $false }
  if ([string]$entry.state -eq 'deleted') { return (-not [string]::IsNullOrWhiteSpace([string]$entry.title)) }
  return (-not [string]::IsNullOrWhiteSpace([string]$entry.title) -and $null -ne $entry.body -and -not [string]::IsNullOrWhiteSpace([string]$entry.state) -and -not [string]::IsNullOrWhiteSpace([string]$entry.created))
}

# items.json 由 fetch.ps1 的 Issue API 分页快照提供本体；缓存缺失字段的编号才请求 REST。
$staged = @{}
foreach ($item in $feedItems) {
  if (-not $item.issue) { continue }
  # 旧 RSS 记录没有 title/state，仅作为需要补取的编号，避免空字段覆盖完整缓存。
  if (-not ([string]$item.title).Trim() -or -not ([string]$item.state).Trim()) { continue }
  $number = [string]$item.issue
  if ($aliasMap.ContainsKey($number)) { $number = $aliasMap[$number] }
  $bodyValue = if ($null -ne $item.body) { [string]$item.body } else { [string]$item.text }
  $staged[[int]$number] = [pscustomobject]@{
    number = $number
    title = [string]$item.title
    state = [string]$item.state
    labels = [string]$item.labels
    created = if ($item.created) { [string]$item.created } else { [string]$item.utc }
    comments = if ($null -ne $item.comments) { [int]$item.comments } else { 0 }
    body = $bodyValue
    emptyBody = [string]::IsNullOrWhiteSpace($bodyValue)
  }
}
$missing = @($numbers | Where-Object {
  $num = [int]$_
  $candidate = if ($staged.ContainsKey($num)) { $staged[$num] } else { $cache[$num] }
  -not (Test-CompleteIssue $candidate)
})
$useGh = $false
$failureReason = ''
$rateLimited = $false
$ghFailures = 0
try {
  gh auth status *> $null
  $useGh = $LASTEXITCODE -eq 0
} catch { $failureReason = $_.Exception.Message }
if (-not $useGh) { $failureReason = 'gh authentication unavailable' }

if ($useGh) {
  foreach ($n in $missing) {
    try {
      $response = @(gh api "repos/ruanyf/weekly/issues/$n" 2>&1)
      $exitCode = $LASTEXITCODE
      $json = ($response | ForEach-Object { "$_" }) -join "`n"
      if ($exitCode -ne 0) {
        # 已删除的 Issue 是终态，不应让整个缓存永远卡在同一检查点。
        if ($json -match 'HTTP 410|"status"\s*:\s*"410"|This issue was deleted|HTTP 404|"status"\s*:\s*"404"|Not Found') {
          $staged[[int]$n] = [pscustomobject]@{ number="$n"; title="[已删除] Issue #$n"; state='deleted'; labels=''; created=''; comments=0; body=''; emptyBody=$true }
          continue
        }
        throw $json
      }
      $i = $json | ConvertFrom-Json
      if ($i.pull_request) { throw "Issue #$n resolved to a pull request" }
      if ($null -eq $i.title -or $null -eq $i.state -or $null -eq $i.created_at) { throw "Issue #$n missing required fields" }
      $bodyValue = if ($null -ne $i.body) { [string]$i.body } else { '' }
      $staged[[int]$n] = [pscustomobject]@{
        number = "$n"
        title = [string]$i.title
        state = [string]$i.state
        labels = (($i.labels | ForEach-Object { $_.name }) -join ',')
        created = [string]$i.created_at
        comments = [int]$i.comments
        body = $bodyValue
        emptyBody = [string]::IsNullOrWhiteSpace($bodyValue)
      }
    } catch {
      $ghFailures++
      $failureReason = "Issue #${n}: $($_.Exception.Message)"
      $rateLimited = $failureReason -match '403|429|rate.?limit'
      break
    }
  }
}

# 原子更新：任一缺项请求失败时不落盘，不覆盖旧缓存。
$success = $useGh -and $ghFailures -eq 0
if ($success) {
  foreach ($key in $staged.Keys) { $cache[$key] = $staged[$key] }
  if ($cache.Count -gt 0) {
    $cacheTemp = "$cachePath.tmp"
    foreach ($key in $staged.Keys) { $cache[[int]$key] = $staged[$key] }
    ConvertTo-Json -InputObject @($cache.Values | Sort-Object { [int]$_.number }) -Depth 5 | Set-Content -Path $cacheTemp -Encoding utf8
    Move-Item -LiteralPath $cacheTemp -Destination $cachePath -Force
  }
}
$missingAfter = @($numbers | Where-Object { -not (Test-CompleteIssue $cache[[int]$_]) })
[pscustomobject]@{
  fetched = $staged.Count
  requested = $numbers.Count
  cached = $cache.Count
  missing = $missing.Count
  missingAfter = $missingAfter.Count
  emptyBody = @($cache.Values | Where-Object emptyBody).Count
  ghMode = $useGh
  ghFailures = $ghFailures
  rateLimited = $rateLimited
  success = $success
  failureReason = $failureReason
  generatedAt = [datetimeoffset]::Now.ToString('o')
} | ConvertTo-Json | Set-Content (Join-Path $data 'refresh-status.json') -Encoding utf8
Write-Output ("FETCHED={0} / {1}; CACHE={2}; MISSING_BEFORE={3}; MISSING_AFTER={4}; EMPTY_BODY={5}; GH={6}; RATE_LIMITED={7}; SUCCESS={8}" -f $staged.Count, $numbers.Count, $cache.Count, $missing.Count, $missingAfter.Count, @($cache.Values | Where-Object emptyBody).Count, $useGh, $rateLimited, $success)
