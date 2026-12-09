$ErrorActionPreference = 'stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$root = Split-Path -Parent $PSScriptRoot
$data = Join-Path $root 'data'
New-Item -ItemType Directory -Force -Path $data | Out-Null

$feed = 'http://127.0.0.1:1200/github/comments/ruanyf/weekly'
$r = Invoke-WebRequest -Uri $feed -UseBasicParsing -TimeoutSec 40
[xml]$x = $r.Content
$ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
$ns.AddNamespace('dc', 'http://purl.org/dc/elements/1.1/')

$rows = New-Object System.Collections.Generic.List[object]
$i = 0
foreach ($it in $x.rss.channel.item) {
  $i++
  $desc = [string]$it.description
  # Notification links may carry personal unsubscribe/session material.
  $desc = $desc -replace 'https://github\.com/notifications/[^\s"<>]+', '[notification-link-redacted]'
  $desc = $desc -replace '(email_token=)[^&\s"<>]+', '$1[redacted]'
  $plain = [System.Net.WebUtility]::HtmlDecode($desc)
  $plain = ($plain -replace '<[^>]+>', ' ') -replace '\s+', ' '
  $issue = ''
  if ($it.link -match 'issues/(\d+)') { $issue = $Matches[1] }
  $creatorNode = $it.SelectSingleNode('dc:creator', $ns)
  $author = '?'
  if ($creatorNode) { $author = $creatorNode.InnerText }
  $hrefs = New-Object System.Collections.Generic.List[string]
  foreach ($m in [regex]::Matches($desc, 'href="([^"]+)"')) { $hrefs.Add($m.Groups[1].Value) }
  $dt = [datetime]::Parse($it.pubDate, [System.Globalization.CultureInfo]::InvariantCulture)
  $rows.Add([pscustomobject]@{
      idx    = $i
      issue  = $issue
      author = $author
      date   = $dt.ToString('yyyy-MM-dd')
      time   = $dt.ToString('yyyy-MM-dd HH:mm')
      utc    = $it.pubDate
      links  = ($hrefs -join ' ;; ')
      text   = $plain
  })
}

$rows | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 (Join-Path $data 'items.json')
Write-Output ("FETCHED={0} COVERAGE={1} .. {2}" -f $rows.Count, $rows[-1].utc, $rows[0].utc)
