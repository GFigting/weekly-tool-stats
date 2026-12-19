# 工具分类器：Issue 标题 + 正文双信号，命中唯一「核心用途」分类才自动归类。
# 供 period-report.ps1 与 gen-site.ps1 共用，避免两处规则漂移。
#
# 设计要点：
# 1. 只按「核心用途」计分；运行平台（macOS / Android / 浏览器 / Rust）不作为分类依据，
#    否则简历工具会因为「浏览器」被算成系统工具、音乐播放器会因为「Android」被算成系统工具。
# 2. 每个概念组（同义词）每段文本只计一次，避免「大模型」和「模型」重复加分。
# 3. 英文关键词按词边界匹配并先剔除 URL，避免 UI 命中 GPUI、AI 命中 mail 或链接路径。
# 4. 同分时按固定优先级消歧（产品形态优先于能力修饰）；两个非 AI 用途同分才算真冲突。

$script:CategoryConcepts = [ordered]@{
  '求职与职场' = @(
    @{ k = @('简历', 'resume') }, @{ k = @('面试', 'interview') },
    @{ k = @('招聘', '求职', '岗位') }, @{ k = @('ATS') }, @{ k = @('远程工作') }
  )
  '财务与数据分析' = @(
    @{ k = @('基金') }, @{ k = @('股票', '行情') }, @{ k = @('财务', '记账', '发票', '对账') },
    @{ k = @('报表', '数据可视') }, @{ k = @('投资', '理财', '量化') }, @{ k = @('持仓', '定投', '交易') }
  )
  '翻译与语言' = @(
    @{ k = @('翻译', 'translate', 'translation') }, @{ k = @('字幕', 'subtitle') }, @{ k = @('双语') },
    @{ k = @('语音识别', '离线识别', 'OCR', '听写', '转写') }, @{ k = @('会议助手', '会议记录') }
  )
  '文档与知识管理' = @(
    @{ k = @('笔记', 'note') }, @{ k = @('知识管理', '知识库') }, @{ k = @('Markdown') }, @{ k = @('Wiki') },
    @{ k = @('文档', 'document') }, @{ k = @('写作', '编辑器', 'editor') }, @{ k = @('大纲') },
    @{ k = @('双向链接') }, @{ k = @('小说', '章节', '故事线') }
  )
  '设计与内容制作' = @(
    @{ k = @('设计', 'design') }, @{ k = @('截图', 'screenshot') }, @{ k = @('录屏', '屏幕录制') },
    @{ k = @('原型', 'prototype') }, @{ k = @('UI', '界面') }, @{ k = @('配色') }, @{ k = @('图片', '图像') },
    @{ k = @('绘图') }, @{ k = @('海报') }, @{ k = @('动图', 'GIF') }, @{ k = @('剪辑') }, @{ k = @('拼豆') }
  )
  '开发与前端工程' = @(
    @{ k = @('开发者', 'developer') }, @{ k = @('前端', '后端') }, @{ k = @('API') }, @{ k = @('SDK') },
    @{ k = @('CLI', '命令行') }, @{ k = @('Git') }, @{ k = @('代码', 'code') }, @{ k = @('编译', '调试', 'debug') },
    @{ k = @('组件库', '组件') }, @{ k = @('框架', 'framework') }, @{ k = @('数据库', 'database') },
    @{ k = @('Docker') }, @{ k = @('终端', 'terminal') }, @{ k = @('Rust', 'TypeScript', 'Python', 'C++') },
    @{ k = @('协议栈') }, @{ k = @('DevTools') }
  )
  '系统与服务器' = @(
    @{ k = @('服务器', 'server') }, @{ k = @('SSH') }, @{ k = @('远程桌面') }, @{ k = @('文件传输', 'SFTP') },
    @{ k = @('邮箱', '邮件', 'mail') }, @{ k = @('桌面客户端', '桌面应用', '桌面工具') },
    @{ k = @('邮箱客户端', '邮件客户端') }, @{ k = @('桌面端') },
    @{ k = @('菜单栏', '托盘') }, @{ k = @('风扇') }, @{ k = @('驱动') }, @{ k = @('安装包') },
    @{ k = @('系统工具') }, @{ k = @('文件管理') }, @{ k = @('剪贴板') }
  )
  'AI 与 Agent' = @(
    @{ k = @('提示词', 'prompt'); w = 2 },
    @{ k = @('AI', 'Agent', '智能体') },
    @{ k = @('大模型', 'LLM', 'GPT', 'Claude', 'Codex', '模型') },
    @{ k = @('MCP') }, @{ k = @('RAG') }, @{ k = @('对话', '聊天', 'chat', '会话') },
    @{ k = @('会话编排', '多智能体', '多 Agent') }
  )
  '媒体与下载' = @(
    @{ k = @('播放器', 'player') }, @{ k = @('音乐', 'music') }, @{ k = @('视频', 'video') },
    @{ k = @('影视', '电影', '剧集') }, @{ k = @('音频') }, @{ k = @('下载', 'download') }, @{ k = @('网盘') },
    @{ k = @('种子', 'torrent', 'BT') }, @{ k = @('直播') }, @{ k = @('弹幕') }
  )
  '信息检索与聚合' = @(
    @{ k = @('搜索', '检索', 'search') }, @{ k = @('聚合', '汇总') }, @{ k = @('RSS') }, @{ k = @('订阅') },
    @{ k = @('信息流') }, @{ k = @('导航') }, @{ k = @('榜单') }, @{ k = @('爬取', '采集', 'crawler') },
    @{ k = @('监控') }
  )
  '生活与教育' = @(
    @{ k = @('学习', '教育') }, @{ k = @('儿童') }, @{ k = @('日历', '黄历') }, @{ k = @('健康', '健身') },
    @{ k = @('专注', '番茄钟') }, @{ k = @('棋') }, @{ k = @('穴位') }, @{ k = @('天气') }
  )
}

# 同分消歧顺序：产品形态（求职/财务/翻译/文档/设计/开发/系统）先于能力修饰（AI），
# 媒体、聚合、生活类放在最后。仅用于打破同分，不改变各分类的命中条件。
$script:CategoryTieBreak = @(
  '求职与职场', '财务与数据分析', '翻译与语言', '文档与知识管理', '设计与内容制作',
  '开发与前端工程', '系统与服务器', 'AI 与 Agent', '媒体与下载', '信息检索与聚合', '生活与教育'
)

function Get-CleanSignalText {
  param([string]$Text)
  if (-not $Text) { return '' }
  # 链接、代码围栏与图片地址里的英文词不参与分类。
  $t = [regex]::Replace($Text, 'https?://\S+', ' ')
  return $t
}

function Test-KeywordHit {
  param([string]$Text, [string]$Keyword)
  if (-not $Text -or -not $Keyword) { return $false }
  if ($Keyword -match '^[\x00-\x7F]+$') {
    # 英文/缩写按词边界匹配：GPUI 不算 UI，mail 不算 AI。
    $pattern = '(?<![A-Za-z0-9])' + [regex]::Escape($Keyword) + '(?![A-Za-z0-9])'
    return [regex]::IsMatch($Text, $pattern, 'IgnoreCase')
  }
  return $Text.IndexOf($Keyword, [StringComparison]::OrdinalIgnoreCase) -ge 0
}

function Get-TextSignalScore {
  param([string]$Text, [string]$Category)
  if (-not $Text -or -not $script:CategoryConcepts.Contains($Category)) { return 0 }
  $clean = Get-CleanSignalText $Text
  $score = 0
  foreach ($concept in $script:CategoryConcepts[$Category]) {
    $weight = if ($concept.ContainsKey('w')) { [int]$concept.w } else { 1 }
    foreach ($keyword in $concept.k) {
      if (Test-KeywordHit -Text $clean -Keyword $keyword) { $score += $weight; break }
    }
  }
  return $score
}

function Get-CategoryFromTwoSignals {
  <#
    返回 { Category, Basis, TitleScore, BodyScore, Total } 或 $null。
    - 标题与正文同时命中同一分类 → 自动归类（双信号）
    - 单侧命中、或两个非 AI 分类同分 → 返回 $null，交由人工复核
    诊断信息写入 $script:LastClassification，供报告说明待复核原因。
  #>
  param([string]$Title, [string]$Body)

  $candidates = @()
  foreach ($category in $script:CategoryConcepts.Keys) {
    $titleScore = Get-TextSignalScore -Text $Title -Category $category
    $bodyScore = Get-TextSignalScore -Text $Body -Category $category
    if ($titleScore -le 0 -or $bodyScore -le 0) { continue }
    $candidates += [pscustomobject]@{
      Category   = $category
      TitleScore = $titleScore
      BodyScore  = $bodyScore
      Total      = $titleScore * 2 + $bodyScore
    }
  }

  $script:LastClassification = [pscustomobject]@{
    Status     = 'unclassified'
    Candidates = @()
    Reason     = ''
  }

  if ($candidates.Count -eq 0) {
    $script:LastClassification.Reason = '标题与正文未同时命中同一分类'
    return $null
  }

  $ranked = @($candidates | Sort-Object -Property @{ Expression = 'Total'; Descending = $true }, @{ Expression = { $script:CategoryTieBreak.IndexOf($_.Category) } })
  $top = $ranked[0]
  $product = @($ranked | Where-Object { $_.Category -ne 'AI 与 Agent' } | Select-Object -First 1)
  $bestProduct = if ($product.Count) { $product[0] } else { $null }

  # AI 是横切能力（「AI 邮箱」「AI 驱动的 Git 客户端」「带 AI 的简历工具」），
  # 只有当 AI 信号明显强于产品形态（领先 ≥ AI_MARGIN）时才把项目归为 AI 类；
  # 领先不足时以产品形态为准，避免每个加了 AI 功能的工具都被吸进 AI 分类。
  $aiMargin = 2
  if ($top.Category -eq 'AI 与 Agent' -and $bestProduct -and ($top.Total - $bestProduct.Total) -lt $aiMargin) {
    $second = $top
    $top = $bestProduct
  } else {
    $second = if ($ranked.Count -gt 1) { $ranked[1] } else { $null }
  }

  # 两个非 AI 用途同分才是真冲突，必须人工判断。
  if ($second -and $second.Total -eq $top.Total -and $top.Category -ne 'AI 与 Agent' -and $second.Category -ne 'AI 与 Agent') {
    $script:LastClassification = [pscustomobject]@{
      Status     = 'conflict'
      Candidates = @($top.Category, $second.Category)
      Reason     = "用途冲突：$($top.Category) / $($second.Category)"
    }
    return $null
  }

  $script:LastClassification = [pscustomobject]@{
    Status     = 'classified'
    Candidates = @($ranked | ForEach-Object { $_.Category })
    Reason     = ''
  }
  return [pscustomobject]@{
    Category   = $top.Category
    Basis      = '标题+正文'
    TitleScore = $top.TitleScore
    BodyScore  = $top.BodyScore
    Total      = $top.Total
    RunnerUp   = if ($second) { $second.Category } else { $null }
  }
}
