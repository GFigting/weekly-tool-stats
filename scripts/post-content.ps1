# Issue 投稿内容共用：原样正文 + 单独提取源链接，不执行投稿 HTML。
function Remove-InvalidXmlChars([string]$Text) {
    if ($null -eq $Text) { return '' }
    $builder = [System.Text.StringBuilder]::new($Text.Length)
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if (($code -ge 0x20) -or $code -in @(0x09,0x0A,0x0D)) { [void]$builder.Append($ch) }
    }
    return $builder.ToString()
}
function Test-SelfIntroIssueTitle([string]$Title) {
    return ($Title -match '自荐' -and $Title -notmatch '文章自荐|资料投稿|周刊问题|招聘|勘误|错误指正')
}
function New-BodyHtml([string]$text) {
    $text = Remove-InvalidXmlChars $text
    $encoded = [System.Net.WebUtility]::HtmlEncode($text).Replace(' ', '&#32;').Replace("`t", '&#9;').Replace("`r", '&#13;')
    return '<div style="white-space:pre-wrap;overflow-wrap:anywhere">' + $encoded + '</div>'
}
function Get-ExtractedLinks([string]$text) {
    $urls = [System.Collections.Generic.List[string]]::new()
    foreach ($m in [regex]::Matches($text, 'https?://[^\s<>"\x27\u4e00-\u9fff]+')) {
        $u = $m.Value -replace '&amp;', '&'
        $u = $u.TrimEnd([char[]]'.，。；;!！?？')
        # 去掉 Markdown 包装符和空格前的说明尾巴；保留 URL 内配对括号。
        while ($u.EndsWith(')') -and ([regex]::Matches($u, '\)').Count -gt [regex]::Matches($u, '\(').Count)) { $u = $u.Substring(0,$u.Length-1) }
        $opens = [regex]::Matches($u, '\(').Count
        $closes = [regex]::Matches($u, '\)').Count
        if ($opens -gt $closes) {
            $depth = 0; $cut = -1
            for ($i = 0; $i -lt $u.Length; $i++) { if ($u[$i] -eq '(') { $depth++ } elseif ($u[$i] -eq ')') { $depth-- }; if ($depth -gt 0 -and $cut -lt 0) { $cut = $i } }
            if ($cut -ge 0) { $u = $u.Substring(0,$cut) }
        }
        $u = $u.TrimEnd([char[]]']')
        if ($u -match '^https?://github\.com/ruanyf/weekly/(issues|pull)' -or $u -match '^https?://github\.com/notifications/') { continue }
        $uri = $null
        if ([uri]::TryCreate($u,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('http','https') -and -not $urls.Contains($u)) { $urls.Add($u) }
    }
    return ,$urls
}
