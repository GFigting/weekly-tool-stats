# weekly-tool-stats

统计 `ruanyf/weekly`（科技爱好者周刊）Issue 评论中出现的**工具项目**：分类、去重、标注北京时间，输出 Markdown 与 CSV。数据来自本地 RSSHub 实例。

## 数据口径

- 数据源：`http://127.0.0.1:1200/github/comments/ruanyf/weekly`
- RSS 只返回**最近 100 条评论**，`limit` / `offset` 参数无效，因此报告是**评论快照**，不是全年全量。
- 当前快照覆盖：`2026-11-22 23:26` 至 `2026-12-09 11:07`（北京时间）。最新覆盖范围以日期报告为准。
- `data/catalog.tsv` 是人工整理的项目目录，一列一个项目：`issue / category / name / intro`。同一项目的重复 Issue 在 `scripts/export.ps1` 中按别名合并。
- `data/items.json` 是 RSS 评论快照；`data/issues.json` 是 GitHub Issue 元数据快照。
- 时间统一为北京时间 `Asia/Shanghai`（UTC+8）；「投稿时间」取 Issue 创建时间，非软件首发时间。
- 排除招聘帖、周刊勘误、撤回项与跨年旧帖；作者声称的性能/隐私特性未经独立验证。

## 运行结果

- `reports/2026-tools.md`：分类统计表 + 逐项介绍
- `reports/2026-tools.csv`：结构化清单（分类、工具、介绍、时间、Issue 链接）

2026 年快照共 **49 个项目/套件**，分 11 类：AI 与 Agent 8、系统与服务器 6、开发与前端工程 5、设计与内容制作 5、财务与数据分析 4、翻译与语言 4、生活与教育 4、文档与知识管理 4、信息检索与聚合 4、媒体与下载 3、求职与职场 2。

## 用法

需要 PowerShell 7+、`gh` CLI（仅刷新 Issue 元数据时）、本机可访问上面的 RSSHub 地址。

```powershell
# 全流程：抓 RSS -> 刷新 Issue 元数据 -> 生成报告
./scripts/run-all.ps1

# 只重新生成报告（不联网，使用已提交的数据快照）
./scripts/export.ps1 -Year 2026
```

`fetch.ps1` 和 `issues.ps1` 会覆盖 `data/` 下的快照文件；`export.ps1` 只写 `reports/`。

## 定时任务

已注册系统定时任务「统计每周周刊工具情况」，每 2 天 09:00（北京时间）在原任务会话执行，操作目录为本仓库。

每次额外生成 `reports/YYYY-MM-DD-tools.md` 与 `.csv`，统计本周（周一零时至运行时间）的有评论项目线索。投稿时间待核验的条目单列，保留于 `data/pending-review.json`；不把待核验条目直接算作正式新增。元数据接口限流时停止请求并保留缓存，状态写入 `data/refresh-status.json`。
