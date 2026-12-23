# 分类图标：内联 SVG（线性 stroke 风格），不引入图标字体、外链或额外图片请求。
# 站点与周报共用同一份映射，避免「站点有图标、报告没有」的口径漂移。
#
# 约定：
# 1. 只画「分类用途」本身，不画运行平台（Windows / Mac / 浏览器），与分类规则一致。
# 2. 全部使用 24x24 viewBox、stroke=currentColor、fill=none，跟随文字颜色与选中态反色。
# 3. 图标是装饰：外层一律 aria-hidden，分类名仍以文本提供，屏幕阅读器不依赖图标。

$script:CategoryIconPaths = [ordered]@{
  # 筛选入口
  '全部工具'   = '<rect x="3" y="3" width="7" height="7" rx="1.6"/><rect x="14" y="3" width="7" height="7" rx="1.6"/><rect x="3" y="14" width="7" height="7" rx="1.6"/><rect x="14" y="14" width="7" height="7" rx="1.6"/>'
  '今日新增'   = '<polygon points="13 2 4 13 11 13 10 22 20 10 13 10 13 2"/>'
  '本周新增'   = '<rect x="3" y="5" width="18" height="16" rx="2"/><line x1="16" y1="3" x2="16" y2="7"/><line x1="8" y1="3" x2="8" y2="7"/><line x1="3" y1="10" x2="21" y2="10"/><line x1="9" y1="15" x2="9.01" y2="15"/><line x1="13" y1="15" x2="13.01" y2="15"/>'

  # 分类
  '求职与职场' = '<rect x="2" y="7" width="20" height="14" rx="2"/><path d="M16 21V5a2 2 0 0 0-2-2h-4a2 2 0 0 0-2 2v16"/>'
  '财务与数据分析' = '<line x1="6" y1="20" x2="6" y2="13"/><line x1="12" y1="20" x2="12" y2="5"/><line x1="18" y1="20" x2="18" y2="9"/><line x1="3" y1="20" x2="21" y2="20"/>'
  '翻译与语言' = '<polyline points="4 7 4 4 20 4 20 7"/><line x1="9" y1="20" x2="15" y2="20"/><line x1="12" y1="4" x2="12" y2="20"/>'
  '文档与知识管理' = '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/>'
  '设计与内容制作' = '<path d="M12 19l7-7 3 3-7 7-3-3z"/><path d="M18 13l-1.5-7.5L2 2l3.5 14.5L13 18l5-5z"/><path d="M2 2l7.6 7.6"/><circle cx="11" cy="11" r="2"/>'
  '开发与前端工程' = '<polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/>'
  '桌面与效率工具' = '<rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/>'
  '安全与隐私' = '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><polyline points="9 12 11 14 15 10"/>'
  '远程与跨设备' = '<path d="M2 16.1A5 5 0 0 1 5.9 20M2 12.05A9 9 0 0 1 9.95 20M2 8V6a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-6"/><line x1="2" y1="20" x2="2.01" y2="20"/>'
  '游戏与娱乐' = '<rect x="2" y="6" width="20" height="12" rx="6"/><line x1="6" y1="12" x2="10" y2="12"/><line x1="8" y1="10" x2="8" y2="14"/><line x1="15" y1="12" x2="15.01" y2="12"/><line x1="18" y1="10" x2="18.01" y2="10"/>'
  '系统与服务器' = '<rect x="2" y="2" width="20" height="8" rx="2"/><rect x="2" y="14" width="20" height="8" rx="2"/><line x1="6" y1="6" x2="6.01" y2="6"/><line x1="6" y1="18" x2="6.01" y2="18"/>'
  'AI 与 Agent' = '<rect x="4" y="4" width="16" height="16" rx="2"/><rect x="9" y="9" width="6" height="6" rx="1"/><line x1="9" y1="1" x2="9" y2="4"/><line x1="15" y1="1" x2="15" y2="4"/><line x1="9" y1="20" x2="9" y2="23"/><line x1="15" y1="20" x2="15" y2="23"/><line x1="20" y1="9" x2="23" y2="9"/><line x1="20" y1="15" x2="23" y2="15"/><line x1="1" y1="9" x2="4" y2="9"/><line x1="1" y1="15" x2="4" y2="15"/>'
  '媒体与下载' = '<rect x="2" y="2" width="20" height="20" rx="2.2"/><line x1="7" y1="2" x2="7" y2="22"/><line x1="17" y1="2" x2="17" y2="22"/><line x1="2" y1="12" x2="22" y2="12"/><line x1="2" y1="7" x2="7" y2="7"/><line x1="2" y1="17" x2="7" y2="17"/><line x1="17" y1="7" x2="22" y2="7"/><line x1="17" y1="17" x2="22" y2="17"/>'
  '信息检索与聚合' = '<circle cx="11" cy="11" r="7.5"/><line x1="21" y1="21" x2="16.3" y2="16.3"/>'
  '生活与教育' = '<path d="M22 9.5L12 4 2 9.5l10 5.5 10-5.5z"/><path d="M6 11.8V17c0 1.9 2.7 3.4 6 3.4s6-1.5 6-3.4v-5.2"/>'
  '内容与阅读' = '<path d="M2 3.5h6a4 4 0 0 1 4 4V21a3 3 0 0 0-3-3H2z"/><path d="M22 3.5h-6a4 4 0 0 0-4 4V21a3 3 0 0 1 3-3h7z"/>'

  # 非分类状态
  '待分类' = '<path d="M20.6 15.3A8.5 8.5 0 1 0 15.3 20.6"/><path d="M9.1 9a3 3 0 0 1 5.8 1c0 2-3 3-3 3"/><line x1="12" y1="17" x2="12.01" y2="17"/><path d="M20 16v4"/><path d="M20 22.5v.01"/>'
  '待核验' = '<circle cx="12" cy="12" r="9.5"/><line x1="12" y1="7.5" x2="12" y2="13"/><line x1="12" y1="16.5" x2="12.01" y2="16.5"/>'
}

# 按分类名取图标。报告里的状态名带括号（「待分类（名称已识别）」），
# 这里按前缀兜底，避免新增状态名时整列退化成无图标。
function Get-CategoryIconBody {
  param([string]$Category)
  $key = ([string]$Category).Trim()
  if ($script:CategoryIconPaths.Contains($key)) { return $script:CategoryIconPaths[$key] }
  if ($key -like '待分类*') { return $script:CategoryIconPaths['待分类'] }
  if ($key -like '待核验*') { return $script:CategoryIconPaths['待核验'] }
  return $script:CategoryIconPaths['待分类']
}

function New-CategoryIcon {
  param([string]$Category, [string]$Class = 'ico')
  $body = Get-CategoryIconBody $Category
  return '<svg class="' + $Class + '" viewBox="0 0 24 24" aria-hidden="true" focusable="false">' + $body + '</svg>'
}

# 站点图标（favicon）：深蓝底 + 柠檬绿「W」，与站点头部品牌标记同形。
$script:SiteIconSvg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect width="32" height="32" rx="8" fill="#10243a"/><path d="M8 11l3 10 3-7 3 7 3-10" fill="none" stroke="#d7fa70" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>'
