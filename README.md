# weekly-tool-stats

统计 `ruanyf/weekly`（科技爱好者周刊）中标题明确含「自荐」的 **Issue 投稿帖**：分类、去重、展示完整标题与正文，并标注北京时间，生成 HTML 报告。数据通过已认证 GitHub CLI 分页拉取 Issue 投稿帖。

## 当前实现（2026-12 更新）

以下规则取代旧版 RSS 评论快照描述：

- `fetch.ps1` 调用 `repos/ruanyf/weekly/issues`，每页 100 条、排除 PR，按 Issue 编号去重；不是 `issues/comments`。API 的 `since` 按更新时间过滤，请求下界回退一天，新增计数严格使用创建时间 `(windowFromUtc, windowToUtc]`。
- 仅收录标题含「自荐」的工具投稿；文章自荐、资料、招聘、勘误与人工排除项剔除。人工目录仅作为分类信号，不绕过自荐筛选。
- 首页默认单列列表，完整保留 Issue 标题和正文；正文以转义原文展示，源 URL 单独生成链接，新标签页打开。搜索、分类、今日/本周筛选均可组合使用。目录支持页码分页（每页 60 条，可跳页），全量数据由带版本号的 catalog.json 提供并预加载，加载失败自动重试。
- 收藏 / 已读：卡片底部按钮记录到 localStorage（`weekly-tool-stats:marks:v2`，`{fav:{issue:ts}, read:{issue:ts}}`，时间戳用于合并）。侧栏「我的收藏 / 未读 / 已读」筛选并显示计数。点击「查看原始投稿」自动记为已读。
- 跨设备同步：侧栏「我的同步」填 GitHub Token（仅 gist 权限）后自动读写私有 Gist `weekly-tool-stats-marks.json`（Gist ID 留空则自动创建）。按条目的时间戳 LWW 合并；也支持导出/导入 JSON 与复制同步码。Token 只存本机 localStorage，不写进仓库。
- `issues.ps1` 优先从 API 投稿快照同步元数据，仅对缺失编号使用 REST 补取。空正文保留并标记；404/410 记录失效终态。认证或其他请求失败保留旧缓存及检查点。
- 评论数来自 GitHub Issue 的 `comments` 元数据，与新增投稿数、项目数量分开。
- 分类以 Issue 标题为准（2026-12-29 起）：人工目录优先；未收录项目仅按标题用途自动分类，正文只用于介绍，不要求标题与正文一致。标题未命中用途或标题内部用途冲突时待人工复核；历史日报保留当时口径。
- 手动回填：`./scripts/fetch.ps1 -FullBackfill -DeferCheckpoint`，默认从 2026-11-01 UTC 起。回填窗口会如实写入日志；日常运行用 `./scripts/run-all.ps1`。
- 内容与产物回归：`./scripts/test-post-content.ps1`；分类回归：`./scripts/test-classify.ps1`。需要 PowerShell 7.5+、已认证 `gh` CLI。
- `data/period-current.json` 保存当期完整结构化报告；RSS 当前期直接消费它，正文包含分类摘要、同步窗口、状态、完整标题/正文及源链接。输出不生成 CSV 报告。

## 旧版数据口径（历史说明）

- 数据源：`http://127.0.0.1:1200/github/issue/ruanyf/weekly`
- Issue RSS 只返回**最近 100 条 Issue**，`limit` / `offset` 参数无效；脚本每次保留这 100 条的完整当前窗口，并通过已认证 `gh` CLI 补齐 Issue 标题、正文和创建时间。报告不是全年全量，超过 RSS 窗口的历史 Issue 需从 GitHub API 补抓。
- 当前快照覆盖时间随每日同步更新，以 `reports/YYYY-MM-DD-tools.html` 中的 RSS 快照覆盖区间为准；最新成功同步的上下界记录在 `data/run-log.json`。
- `data/catalog.tsv` 是人工整理的项目目录，一列一个项目：`issue / category / name / intro`。同一项目的重复 Issue 在 `gen-report.ps1` 中按别名合并。
- **旧分类曾采用标题与正文双信号规则**，自 2026-12-29 起改为以标题为准（`scripts/classify.ps1`）。只按标题用途计分，运行平台（macOS / Android / 浏览器 / Rust）不参与分类；英文关键词按词边界匹配并剔除链接，避免 `UI` 命中 `GPUI`、`AI` 命中 `mail`。AI 属于横切能力：只有当标题 AI 信号比产品形态高出 2 分以上才归入 AI 类，否则按产品形态归类（如 AI 邮箱 → 系统与服务器）。两个非 AI 标题用途同分才算真冲突，保留人工复核并在状态中写明冲突分类。人工目录（`catalog.tsv`）始终优先，自动判定与其冲突时在状态里标注。
- 分类按「产品形态」划分为 16 类，其中「桌面与效率工具」「安全与隐私」「远程与跨设备」「游戏与娱乐」「内容与阅读」是为覆盖托盘常驻、加密/解锁、跨设备协同、玩法与可读内容等形态新增的。分类边界写成注释就近维护：能远程操作另一台机器的画面归「系统与服务器」，键鼠/画面在设备间流动归「远程与跨设备」；文献管理软件归「文档与知识管理」，可读的文章/书单/古籍/档案归「内容与阅读」。编程语言（Rust / Python）与运行平台不计分，只认用途与交付形态（如「Python 库」）。
- `【文章自荐】`、`【资料投稿】`、`【周刊问题】` 产出的是可读内容或勘误反馈，不是可用的软件，统一排除出工具统计（`scripts/exclusions.ps1` 的 `Test-NonToolSubmission`）；`【资源自荐】` 混合两类，逐条由分类器判断。
- Pages 左侧「今日新增」按 Issue 创建日期等于北京时间当天筛选，「本周新增」按北京时间周一 00:00 起筛选，两者都与关键词搜索组合过滤；周报内「今日新增」板块独立于同步窗口，避免零点跨窗时把前一天投稿算进今天。
- 分类图标统一维护在 `scripts/icons.ps1`（内联 SVG，`stroke=currentColor`，无图标字体与额外图片请求），由站点侧栏、工具卡片、周报表格与 RSS 卡片共用同一份映射；新增分类时必须同时补图标，否则退回「待分类」图标。站点 favicon 由同一脚本生成 `docs/icon.svg`。
- Issue 元数据（标题、正文、创建时间）通过已认证的 `gh` CLI 获取（5000 次/小时）；旧缓存缺少 `title`/`body` 会重新补取。认证、请求或字段校验失败时保留旧缓存，不写入部分结果，不推进数据检查点；缺失数量、失败原因和限流状态记录在 `data/refresh-status.json`。
- `data/items.json` 是 RSS Issue 快照；`data/issues.json` 是 GitHub Issue 元数据快照。
- 时间统一为北京时间 `Asia/Shanghai`（UTC+8）；「投稿时间」取 Issue 创建时间，非软件首发时间。
- 每次运行先固定同步上界，再抓取 `(上次成功同步时间, 本次同步上界]`；边界使用 RSS 发布时间（UTC）比较，避免脚本运行期间到达的新评论被提前越过。
- `data/run-log.json` 记录 `lastSyncAtUtc`、`windowFromUtc`、`windowToUtc`、本次新增条数、RSS 窗口覆盖范围和完成时间。迁移旧日志时兼容读取 `lastFetchedUtc`；首跑回溯 30 天。
- `reports/YYYY-MM-DD-tools.html` 主统计是本次成功同步窗口的评论增量；同时另列北京时间周一 00:00 至生成时间的本周累计。这样周一零点周界重置时，上一周末已同步的评论仍会进入当日报告。`data/pending-review.json` 与当日报告主统计使用同一批线索。
- 全流程在评论快照成功落盘且 Issue 刷新成功后才推进同步检查点；失败时检查点保持不变，下次运行重试相同区间。RSS 评论按 Issue、发布时间、作者去重，重复区间可重跑。`fetchedCount` 包含 RSS 窗口内全部评论，`issueCommentCount` 为 Issue 评论，`nonIssueCount` 为 PR 等非 Issue 评论（不进入工具快照）。需要 PowerShell 7.5+，以原始字符串读取检查点，保留 UTC 与小数秒精度。
- RSSHub 目前只返回最新 100 条 Issue。若最早返回 Issue 晚于上次检查点，日志与周报标记 `coverageGap`；快照会收录当前可取得的 Issue 并继续推进检查点。来源本身的 100 条上限可能导致更早历史遗漏；需要全量时以 `gh issue list`/GitHub API 补抓。
- 排除招聘帖、周刊勘误、撤回项与跨年旧帖；`scripts/exclusions.ps1` 统一维护人工排除清单，周报与站点共用同一口径，并原样标注排除原因。作者声称的性能/隐私特性未经独立验证。

## 运行结果

- `reports/YYYY‑MM‑DD-tools.html`：分类统计表 + 逐项介绍（含「项目链接」列）。
- `data/enriched-urls.csv`：100 条评论的首次 URL 提取结果（中间产物，不作为最终交付品）。
- `data/run-log.json`：上次成功同步检查点、每次同步窗口上下界、计数与 RSS 覆盖状态。

## 用法

```powershell
# 全流程：抓 RSS（增量） → 刷新 Issue 元数据 → 生成 HTML 报告（不产生 CSV）
./scripts/run-all.ps1

# 只在已有缓存的情况下重新生成报告（不再次联网，直接使用 data/ 里的快照）
./scripts/gen-report.ps1 -Year 2026

# 离线回归：分类结果、噪声与冲突、认证失败、缓存保留、检查点精度与成功推进
./scripts/test-classify.ps1
./scripts/test-sync.ps1
```

`gen-report.ps1` 与 `fetch.ps1` / `issues.ps1` 会覆盖 `data/` 下的快照文件；`gen-report.ps1` 只写 `reports/`。

## 定时任务

已注册系统定时任务「统计每周周刊工具情况」，每日 09:00（北京时间）在独立会话执行，操作目录为本仓库。

每次生成年度 HTML `reports/YYYY-tools.html` 和当日周报 `reports/YYYY-MM-DD-tools.html`。当日周报主统计本次成功同步窗口 `(windowFromUtc, windowToUtc]` 的工具评论线索，并另列本周（周一零时至运行时间）累计；读取 Issue 标题/正文和评论，将已识别工具归类并附项目相关链接；缺少证据的记录标注待核验。评论数不等同于新工具数。`data/items.json` 累积已抓取评论，`data/run-log.json` 保存同步窗口与成功检查点。RSS 最新 100 条窗口之外的数据可能遗漏；报告会注明同步窗口和覆盖缺口。GitHub 元数据限流时保留缓存并在报告中注明。

## GitHub Pages 部署

- 站点由 `scripts/gen-site.ps1` 从 `data/` 快照与 `reports/` 历史周报生成到 `docs/`（纯静态，含 `.nojekyll`）。
- 仓库需开启 Pages：**Settings → Pages → Source** 选「Deploy from a branch」→ 分支 `main` / 目录 `/docs`。
- 访问地址：`https://GFigting.github.io/weekly-tool-stats/`。
- RSS 订阅：`https://GFigting.github.io/weekly-tool-stats/feed.xml`（每期周报一个条目，摘要含评论/线索数、分类分布和同步窗口；`content:encoded` 为独立移动优先卡片正文，含项目介绍、Issue/项目链接、状态与口径说明，手机窄屏单列、桌面双列；发布时间使用 RFC822）。
- 数据源（`127.0.0.1:1200` 的 RSSHub）仅在本地可用，因此抓取在本地完成后推送；`run-all.ps1` 已包含站点生成步骤，推送 `docs/` 后 Pages 自动发布。
