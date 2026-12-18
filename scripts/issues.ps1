$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$feedItems = Get-Content -Raw (Join-Path $data 'items.json') | ConvertFrom-Json
# 合并 catalog 中的别名（如 12447→12442），保证元数据与目录键一致。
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
    # 旧缓存可能缺少 title/body；仅当字段完整时才视为有效缓存。
    if ($entry.number -and $entry.title -and ($null -ne $entry.body -and "$($entry.body)".Trim())) { $cache[[int]$entry.number] = $entry }
  }
}

# 优先走 gh CLI（已认证，5000/h 配额），未登录或失败时回退匿名 REST。
$useGh = $false
try {
  gh auth status *> $null
  if ($LASTEXITCODE -eq 0) { $useGh = $true }
} catch { $useGh = $false }

$missing = @($numbers | Where-Object { -not $cache.ContainsKey([int]$_) })
$out = New-Object System.Collections.Generic.List[object]
$rateLimited = $false
$ghFailures = 0
foreach ($n in $missing) {
  $entry = $null
  if ($useGh) {
    $json = gh api "repos/ruanyf/weekly/issues/$n" 2>$null
    if ($LASTEXITCODE -eq 0 -and $json) {
      try {
        $i = $json | ConvertFrom-Json
        $entry = [pscustomobject]@{
          number   = $n
          title    = $i.title
          state    = $i.state
          labels   = (($i.labels | ForEach-Object { $_.name }) -join ',')
          created  = $i.created_at
          comments = $i.comments
          body     = ("" + $i.body)
        }
      } catch { $entry = $null }
    }
    if (-not $entry) {
      $ghFailures++
      if ($ghFailures -ge 3) { $rateLimited = $true }  # gh 也失败（限流/网络），停止整轮
    }
  }
  if (-not $entry -and -not $rateLimited) {
    try {
      $u = "https://api.github.com/repos/ruanyf/weekly/issues/$n"
      $i = Invoke-RestMethod -Uri $u -Headers @{ 'User-Agent' = 'weekly-tool-stats'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 25
      $entry = [pscustomobject]@{
        number   = $n
        title    = $i.title
        state    = $i.state
        labels   = (($i.labels | ForEach-Object { $_.name }) -join ',')
        created  = $i.created_at
        comments = $i.comments
        body     = ("" + $i.body)
      }
    } catch {
      Write-Warning ("issue #{0}: {1}" -f $n, $_.Exception.Message)
      if ($_.Exception.Message -match '403|429|rate limit') { $rateLimited = $true; break }
    }
  }
  if ($entry) { $out.Add($entry); $cache[[int]$n] = $entry } elseif ($rateLimited) { break }
  Start-Sleep -Milliseconds 150
}

if ($cache.Count -gt 0) {
  @($cache.Values | Sort-Object number) | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 $cachePath
}
[pscustomobject]@{
  fetched     = $out.Count
  requested   = $numbers.Count
  cached      = $cache.Count
  missing     = $missing.Count
  ghMode      = $useGh
  rateLimited = $rateLimited
  generatedAt = [datetimeoffset]::Now.ToString('o')
} | ConvertTo-Json | Set-Content (Join-Path $data 'refresh-status.json') -Encoding utf8
Write-Output ("FETCHED={0} / {1}; CACHE={2}; MISSING_BEFORE={3}; GH={4}; RATE_LIMITED={5}" -f $out.Count, $numbers.Count, $cache.Count, $missing.Count, $useGh, $rateLimited)
