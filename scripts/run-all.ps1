$ErrorActionPreference = 'stop'
$root = Split-Path -Parent $PSScriptRoot

# ① 捕获本次同步上界，抓取 (上次成功检查点, 本次上界] 的评论并合并快照
& (Join-Path $PSScriptRoot 'fetch.ps1')

# ② 刷新 GitHub Issue 元数据（有缓存则直接使用，遇到 403 rate‑limit 则跳过重试，保留上次快照）
& (Join-Path $PSScriptRoot 'issues.ps1')

# ③ 生成年度 HTML 报告（不再产生 CSV）
& (Join-Path $PSScriptRoot 'gen-report.ps1')

# ④ 生成带当日日期的本周动态报告（HTML）
& (Join-Path $PSScriptRoot 'period-report.ps1')

# ⑤ 生成 GitHub Pages 静态站点（index + weekly 历史周报 + RSS feed）
& (Join-Path $PSScriptRoot 'gen-site.ps1')

Write-Output ("DONE. reports -> {0}" -f (Join-Path $root 'reports'))
