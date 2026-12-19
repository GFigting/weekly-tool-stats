# 工具分类器：标题信号 + 正文信号，两者同时命中才自动归类。
# 供 period-report.ps1 与 gen-site.ps1 共用，避免两处规则漂移。

$script:CategoryRules = [ordered]@{
  'AI 与 Agent' = @(
    'AI', 'Agent', '智能体', '大模型', 'LLM', 'MCP', '提示词', 'prompt',
    'Claude', 'Codex', 'GPT', '对话', '推理', '模型', 'RAG', '知识库问答'
  )
  '翻译与语言' = @(
    '翻译', '字幕', '双语', 'translate', 'translation', '语音识别', 'OCR', '听写', '转写'
  )
  '媒体与下载' = @(
    '下载', '播放器', '音乐', '视频', '影视', '影像', '音频', '网盘', '种子', 'BT', '流媒体', '弹幕', '直播', '影视剧', '短片'
  )
  '财务与数据分析' = @(
    '基金', '股票', '财务', '记账', '发票', '对账', '报表', '行情', '投资', '理财', '量化', '数据可视'
  )
  '求职与职场' = @(
    '简历', '面试', '招聘', '求职', '岗位', 'JD', 'ATS', '远程工作', '职业'
  )
  '文档与知识管理' = @(
    '笔记', '知识管理', 'Markdown', 'Wiki', '文档', '写作', '编辑器', '大纲', '双向链接', '资料室', '小说', '章节', '故事线', '工作台'
  )
  '设计与内容制作' = @(
    '设计', '截图', '录屏', '原型', 'UI', '配色', '图片', '绘图', '海报', '动图', '剪贴', '视频剪辑', '拼豆'
  )
  '开发与前端工程' = @(
    '开发者', '前端', '后端', 'API', 'SDK', 'CLI', 'Git', '代码', '编译', '调试', '组件库', '框架',
    '数据库', 'Docker', '终端', 'Rust', 'TypeScript', '协议栈', 'DevTools'
  )
  '系统与服务器' = @(
    '服务器', 'SSH', '系统', '桌面', 'macOS', 'Mac', 'Windows', 'Linux', 'Android', 'iOS', '浏览器',
    '远程桌面', '文件传输', '进程', '内存', '风扇', '驱动', '安装包', '菜单栏', '刘海', '托盘'
  )
  '生活与教育' = @(
    '学习', '教育', '儿童', '日历', '黄历', '健康', '健身', '专注', '番茄钟', '棋', '穴位', '天气'
  )
  '信息检索与聚合' = @(
    '搜索', '检索', '聚合', 'RSS', '订阅', '信息流', '导航', '榜单', '爬取', '采集', '监控'
  )
}

function Get-TextSignalScore {
  param([string]$Text, [string]$Category)
  if (-not $Text) { return 0 }
  $score = 0
  foreach ($kw in $script:CategoryRules[$Category]) {
    if ($Text.IndexOf($kw, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $score++ }
  }
  return $score
}

function Get-CategoryFromTwoSignals {
  <#
    返回 { Category, Basis, TitleScore, BodyScore }
    - 标题与正文同时命中同一分类 → 自动归类（双信号）
    - 只有单侧命中 → 返回 $null 分类，交由人工复核
  #>
  param([string]$Title, [string]$Body)

  $matches = @()
  foreach ($category in $script:CategoryRules.Keys) {
    $titleScore = Get-TextSignalScore -Text $Title -Category $category
    $bodyScore  = Get-TextSignalScore -Text $Body  -Category $category
    if ($titleScore -le 0 -or $bodyScore -le 0) { continue }
    $total = $titleScore * 2 + $bodyScore   # 标题权重更高
    $matches += [pscustomobject]@{
      Category   = $category
      TitleScore = $titleScore
      BodyScore  = $bodyScore
      Total      = $total
      Basis      = '标题+正文'
    }
  }
  # 多个分类同时具有双信号属于冲突，不按权重猜选。
  if ($matches.Count -eq 1) { return $matches[0] }
  return $null
}
