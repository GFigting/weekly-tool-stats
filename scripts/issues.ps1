$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
$catalog = Import-Csv (Join-Path $data 'catalog.tsv') -Delimiter "`t" -Encoding utf8
$numbers = @($catalog | ForEach-Object { [int]$_.issue } | Sort-Object -Unique)

$out = New-Object System.Collections.Generic.List[object]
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
  }
  Start-Sleep -Milliseconds 150
}
$out | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $data 'issues.json')
Write-Output ("FETCHED={0} / {1}" -f $out.Count, $numbers.Count)
