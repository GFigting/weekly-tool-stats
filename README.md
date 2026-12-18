# weekly-tool-stats

统计 `ruanyf/weekly`（科技爱好者周刊）Issue 评论中出现的**工具项目**：分类、去重、标注北京时间，**HTML 格式报告**。数据来自本地 RSSHub 实例。

## 数据口径

- 数据源：`http://127.0.0.1:1200/github/comments/ruanyf/weekly`
- RSS 只返回**最近 100 条评论**，`limit` / `offset` 参数无效，因此报告是**评论快照**，不是全年全量。
- **当前快照覆盖**：`2026-11-22 23:26` 至 `2026-12-10 11:39`（北京时间）。
- `data/catalog.tsv` 是人工整理的项目目录，一列一个项目：`issue / category / name / intro`。同一项目的重复 Issue 在 `gen-report.ps1` 中按别名合并。
- `data/items.json` 是 RSS 评论快照；`data/issues.json` 是 GitHub Issue 元数据快照。
- 时间统一为北京时间 `Asia/Shanghai`（UTC+8）；「投稿时间」取 Issue 创建时间，非软件首发时间。
- **每日运行只抓“昨日 +  previously‑missed”**（见 `data/run‑log.json` 里的 `lastFetchedUtc`）。
- 排除招聘帖、周刊勘误、撤回项与跨年旧帖；作者声称的性能/隐私特性未经独立验证。

## 运行结果

- `reports/YYYY‑MM‑DD-tools.html`：分类统计表 + 逐项介绍（含「项目链接」列）。
- `data/enriched-urls.csv`：100 条评论的首次 URL 提取结果（中间产物，不作为最终交付品）。
- `data/run-log.json`：上次抓取时间与本次抓取条目数，供次日 `fetch.ps1` 判定「只抓新评论」。

## 用法

```powershell
# 全流程：抓 RSS（增量） → 刷新 Issue 元数据 → 生成 HTML 报告（不产生 CSV）
./scripts/run-all.ps1

# 只在已有缓存的情况下重新生成报告（不再次联网，直接使用 data/ 里的快照）
./scripts/gen-report.ps1 -Year 2026
```

`gen-report.ps1` 与 `fetch.ps1` / `issues.ps1` 会覆盖 `data/` 下的快照文件；`gen-report.ps1` 只写 `reports/`。

## 定时任务

已注册系统定时任务「统计每周周刊工具情况」，每日 09:00（北京时间）在独立会话执行，操作目录为本仓库。

每次生成年度 HTML `reports/YYYY-tools.html` 和当日周报 `reports/YYYY-MM-DD-tools.html`。当日周报统计本周（周一零时至运行时间）的工具评论线索，读取 Issue 标题/正文和评论，将已识别工具归类并附项目相关链接；缺少证据的记录标注待核验。评论数不等同于新工具数。RSS 最新 100 条窗口之外的数据可能遗漏；`data/items.json` 会累积已抓取评论，避免滚动窗口覆盖旧条目。GitHub 元数据限流时保留缓存并在报告中注明。

## GitHub Pages 部署

- 站点由 `scripts/gen-site.ps1` 从 `data/` 快照与 `reports/` 历史周报生成到 `docs/`（纯静态，含 `.nojekyll`）。
- 仓库需开启 Pages：**Settings → Pages → Source** 选「Deploy from a branch」→ 分支 `main` / 目录 `/docs`。
- 访问地址：`https://GFigting.github.io/weekly-tool-stats/`。
- RSS 订阅：`https://GFigting.github.io/weekly-tool-stats/feed.xml`（每期周报一个条目，含摘要与发布时间，RFC822）。
- 数据源（`127.0.0.1:1200` 的 RSSHub）仅在本地可用，因此抓取在本地完成后推送；`run-all.ps1` 已包含站点生成步骤，推送 `docs/` 后 Pages 自动发布。
