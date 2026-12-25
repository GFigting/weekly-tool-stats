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
function Get-BodyImageUrl([string]$raw) {
    if (-not $raw) { return '' }
    $u = [System.Net.WebUtility]::HtmlDecode($raw).Trim().Trim('"', "'")
    if ($u.StartsWith('//')) { $u = 'https:' + $u }
    $uri = $null
    if ([uri]::TryCreate($u, [UriKind]::Absolute, [ref]$uri) -and $uri.Scheme -in @('http', 'https')) { return $u }
    return ''
}

function New-BodyImageHtml([string]$url, [string]$alt, [string]$width, [string]$height) {
    $safeUrl = [System.Net.WebUtility]::HtmlEncode($url)
    $safeAlt = [System.Net.WebUtility]::HtmlEncode([System.Net.WebUtility]::HtmlDecode($alt))
    $style = ''
    $w = 0
    if ($width -and [int]::TryParse(([regex]::Match($width, '\d+').Value), [ref]$w) -and $w -gt 0) {
        if ($w -gt 900) { $w = 900 }
        $style = " style=`"width:${w}px;max-width:100%`""
    }
    return "<img class=`"body-image`" src=`"$safeUrl`" alt=`"$safeAlt`" loading=`"lazy`" decoding=`"async`" referrerpolicy=`"no-referrer`"$style />"
}

function New-BodyHtml([string]$text) {
    $text = Remove-InvalidXmlChars $text
    if (-not $text) { return '<div class="body-rich empty">（Issue 正文为空）</div>' }
    $text = $text.Replace("`r`n", "`n").Replace("`r", "`n")

    # 先把正文里的图片（HTML <img> 与 Markdown ![](...)）抽成占位符，转义后再放回真正的 <img>，
    # 这样只渲染图片元素、不会执行投稿里其它 HTML。
    $images = New-Object System.Collections.Generic.List[string]
    $text = [regex]::Replace($text, '(?is)<img\b[^>]*>', {
        param($m)
        $tag = $m.Value
        $srcM = [regex]::Match($tag, '(?i)\bsrc\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))')
        $altM = [regex]::Match($tag, '(?i)\balt\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))')
        $widthM = [regex]::Match($tag, '(?i)\bwidth\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))')
        $heightM = [regex]::Match($tag, '(?i)\bheight\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))')
        $src = Get-BodyImageUrl ($srcM.Groups[1].Value + $srcM.Groups[2].Value + $srcM.Groups[3].Value)
        if (-not $src) { return $m.Value }
        $alt = $altM.Groups[1].Value + $altM.Groups[2].Value + $altM.Groups[3].Value
        $w = $widthM.Groups[1].Value + $widthM.Groups[2].Value + $widthM.Groups[3].Value
        $h = $heightM.Groups[1].Value + $heightM.Groups[2].Value + $heightM.Groups[3].Value
        $images.Add((New-BodyImageHtml $src $alt $w $h))
        return "@@BODYIMG$($images.Count - 1)@@"
    })
    $text = [regex]::Replace($text, '!\[([^\]]*)\]\((https?://[^)\s]+)\)', {
        param($m)
        $src = Get-BodyImageUrl $m.Groups[2].Value
        if (-not $src) { return $m.Value }
        $images.Add((New-BodyImageHtml $src $m.Groups[1].Value '' ''))
        return "@@BODYIMG$($images.Count - 1)@@"
    })

    $encoded = [System.Net.WebUtility]::HtmlEncode($text)
    # 在已编码文本上做有限 Markdown 排版：只转换常见强调、行内代码、标题和列表，
    # 其余内容继续按原文显示，避免把用户正文当作 HTML 执行。
    $encoded = [regex]::Replace($encoded, '\[([^\]]+)\]\((https?://[^)\s]+)\)', '<a href="$2" target="_blank" rel="noopener">$1</a>')
    $encoded = [regex]::Replace($encoded, '\*\*([^*\n]+)\*\*', '<strong>$1</strong>')
    $encoded = [regex]::Replace($encoded, '__([^_\n]+)__', '<strong>$1</strong>')
    $encoded = [regex]::Replace($encoded, '`([^`\n]+)`', '<code>$1</code>')
    $encoded = [regex]::Replace($encoded, '(?m)^#{1,6}\s+(.+)$', '<span class="body-heading">$1</span>')
    $encoded = [regex]::Replace($encoded, '(?m)^\s*[-*]\s+', '<span class="body-bullet">•</span> ')
    $encoded = $encoded -replace "`n", '<br>'
    for ($i = 0; $i -lt $images.Count; $i++) { $encoded = $encoded.Replace("@@BODYIMG$i@@", $images[$i]) }
    return '<div class="body-rich">' + $encoded + '</div>'
}
function Get-ExtractedLinks([string]$text) {
    $urls = [System.Collections.Generic.List[string]]::new()
    # 正文里已经作为 <img> 渲染的图片地址不算「源项目链接」，避免重复展示。
    $imageUrls = @{}
    foreach ($m in [regex]::Matches($text, '(?is)<img\b[^>]*?\bsrc\s*=\s*["'']([^"'']+)["'']')) {
        $v = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value).Trim()
        if ($v) { $imageUrls[$v] = $true }
    }
    foreach ($m in [regex]::Matches($text, '!\[[^\]]*\]\((https?://[^)\s]+)\)')) { $imageUrls[$m.Groups[1].Value] = $true }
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
        if ($imageUrls.ContainsKey($u)) { continue }
        if ($u -match '(?i)\.(png|jpe?g|gif|webp|svg|bmp|ico|avif)(\?|#|$)') { continue }
        if ($u -match '^https?://github\.com/ruanyf/weekly/(issues|pull)' -or $u -match '^https?://github\.com/notifications/') { continue }
        $uri = $null
        if ([uri]::TryCreate($u,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('http','https') -and -not $urls.Contains($u)) { $urls.Add($u) }
    }
    return ,$urls
}
