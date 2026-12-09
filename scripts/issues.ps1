$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$feedItems = Get-Content -Raw (Join-Path $data 'items.json') | ConvertFrom-Json
$numbers = @(@($catalog | ForEach-Object { [int]$_.issue }) + @($feedItems | Where-Object issue | ForEach-Object { [int]$_.issue }) | Sort-Object -Unique)

$cachePath = Join-Path $data 'issues.json'
$cache = @{}
if (Test-Path $cachePath) {
  foreach ($entry in (Get-Content -Raw $cachePath | ConvertFrom-Json)) { $cache[[int]$entry.number] = $entry }
}
$out = New-Object System.Collections.Generic.List[object]
$rateLimited = $false
foreach ($n in $numbers) {
  try {
    $u = "https://api.github.com/repos/ruanyf/weekly/issues/$n"
    $i = Invoke-RestMethod -Uri $u -Headers @{ 'User-Agent' = 'weekly-tool-stats'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 25
    $out.Add([pscustomobject]@{
        number   = $n
        title    = $i.title
        state    = $i.state
        labels   = (($i.labels | ForEach-Object { $_.name }) -join ',')
        created  = $i.created_at
        comments = $i.comments
        body     = ("" + $i.body)
    })
  } catch {
    Write-Warning ("issue #{0}: {1}" -f $n, $_.Exception.Message)
    if ($_.Exception.Message -match '403|429|rate limit') { $rateLimited = $true; break }
  }
  Start-Sleep -Milliseconds 150
}
foreach ($entry in $out) { $cache[[int]$entry.number] = $entry }
if ($cache.Count -gt 0) {
  @($cache.Values | Sort-Object number) | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 $cachePath
}
[pscustomobject]@{ fetched = $out.Count; requested = $numbers.Count; cached = $cache.Count; rateLimited = $rateLimited; generatedAt = [datetimeoffset]::Now.ToString('o') } | ConvertTo-Json | Set-Content (Join-Path $data 'refresh-status.json') -Encoding utf8
Write-Output ("FETCHED={0} / {1}; CACHE={2}; RATE_LIMITED={3}" -f $out.Count, $numbers.Count, $cache.Count, $rateLimited)
