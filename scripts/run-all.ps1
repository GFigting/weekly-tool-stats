$ErrorActionPreference = 'stop'
$root = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'fetch.ps1')
& (Join-Path $PSScriptRoot 'issues.ps1')
& (Join-Path $PSScriptRoot 'export.ps1')
& (Join-Path $PSScriptRoot 'period-report.ps1')
Write-Output ("DONE. reports -> {0}" -f (Join-Path $root 'reports'))
