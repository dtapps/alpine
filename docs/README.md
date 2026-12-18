# 文档索引

本仓库三个镜像的文档分开维护，结构对称：每个镜像都有自己的「速查页 + 分册索引 + 12 篇分册」，跨镜像重复的机制统一收在 `docs/common/`，镜像分册引用而不复述。仓库根目录还提供一个独立的 GitHub composite action（[github-action.md](github-action.md)），它与镜像是两条消费路径。

| 镜像                             | 速查                                     | 分册索引                               | 分册数量 |
|----------------------------------|------------------------------------------|----------------------------------------|----------|
| Alpine 基础镜像                  | [alpine/README.md](alpine/README.md)     | [alpine/index.md](alpine/index.md)     | 12 篇    |
| Alpine + Chromium 无头浏览器镜像 | [chromium/README.md](chromium/README.md) | [chromium/index.md](chromium/index.md) | 12 篇    |
| Alpine + Firefox 无头浏览器镜像  | [firefox/README.md](firefox/README.md)   | [firefox/index.md](firefox/index.md)   | 12 篇    |

每个镜像的 12 篇里有 6 篇是「镜像专属细节 + 指向共享页」的入口（`ci-pipeline.md`、`images-and-tags.md`、`metadata-and-badges.md`、`security-baseline.md`、`mirrors.md`、`formatting.md`），另 6 篇（`architecture.md`、`getting-started.md`、`dockerfile.md`、`build.md`、`maintenance.md`、`troubleshooting.md`）完全按镜像写。

## 先选镜像

| 你要做的事                                  | 看这里                                                                                                                          |
|---------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------|
| 容器里要 `curl` / `dig` / `nc` 这类排障工具 | [Alpine 基础镜像](alpine/README.md)                                                                                             |
| 容器里要跑无头浏览器（截图、PDF、E2E）      | [Chromium 镜像](chromium/README.md) 或 [Firefox 镜像](firefox/README.md)                                                        |
| 两个都要                                    | 直接用浏览器镜像：它们已叠在本仓库的 Alpine 基座上，继承 `curl` / `nc` / `drill` / `git` / `tar` / `zip`；缺 `dig` 等再派生一层 |

## GitHub Action（alpine-run）

根目录的 [`action.yml`](../action.yml) 是纯 composite action：在原生 runner 上执行命令、导出 env、上传 artifact，不使用容器也不提供 Alpine 工具链。输入、旧输入迁移与维护约定见 [github-action.md](github-action.md)；需要镜像环境时仍按上表选镜像。

## 三个镜像的关系

- **有依赖**：Chromium 与 Firefox 镜像都 `FROM` 本仓库构建的 Alpine 基础镜像（CI 按 `<仓库 slug>:<alpine 版本>` 解析实际版本与 digest 钉住），因此自动继承基座的时区、APK 源与 `curl` / `nc` / `drill` / `git` / `tar` / `zip`。Dockerfile 的默认基座是官方 `alpine:${ALPINE_VERSION}`，只用于不依赖私有仓库的本地构建。`-headless` 只是本地派生配方，CI 不发布。
- **发布有先后**：三条流水线、三条定时任务，CNB 上 Alpine `00:05`（北京）先产基座，Chromium `01:05`、Firefox `02:05` 再消费；GitHub 上 cron 只认 UTC，同为 `00:05 / 01:05 / 02:05` UTC。基座标签不存在时浏览器构建直接失败。
- **标签同构**：三个镜像都用 `<alpine 版本>` / `<major.minor>` / `latest` / `<版本>-linux-{amd64,arm64}` 这 5 个标签；Chromium 与 Firefox 分别在子路径 `dtapp/alpine/chromium`、`dtapp/alpine/firefox`，命名空间独立。
- **共用部分**：根目录的 [CONTRIBUTING.md](../CONTRIBUTING.md)、[SECURITY.md](../SECURITY.md)、`Makefile` 与 `.cnb/workflows/` 里与构建无关的扫描/评审流水线。

## 文档怎么组织

| 文档                     | 内容                                               |
|--------------------------|----------------------------------------------------|
| `README.md`              | 一页速查：镜像里有什么、怎么拉、怎么触发构建       |
| `index.md`               | 分册索引：按目的找入口，以及「事实来源」与维护约定 |
| `dockerfile.md`          | Dockerfile 逐段解析、包清单与体积取舍              |
| `images-and-tags.md`     | 本镜像地址、`version` 映射、变体与 digest 固定     |
| `build.md`               | 本地与 CI 构建、buildx 用法                        |
| `ci-pipeline.md`         | 本镜像的入口、步骤表、冒烟与专属失败               |
| `metadata-and-badges.md` | 本镜像的元数据键、浏览器版本字段、本地核对         |
| `security-baseline.md`   | 本镜像的攻击面与刻意取舍                           |
| `mirrors.md`             | 本镜像换源段的位置与差异                           |
| `getting-started.md`     | 快速上手与常见用法                                 |
| `maintenance.md`         | 补丁节奏、版本升级、周期性检查                     |
| `troubleshooting.md`     | 症状到处置的排查手册                               |
| `formatting.md`          | 本镜像相关路径与格式化命令                         |

## 共享分册（docs/common/）

跨三个镜像重复的机制只在这里写一份：

| 文档                                                       | 内容                                                                                | 引用它的镜像分册              |
|------------------------------------------------------------|-------------------------------------------------------------------------------------|-------------------------------|
| [common/ci-and-schedules.md](common/ci-and-schedules.md)   | 三条流水线的组织、`include`、锚点、imports/source、runner、插件、按钮、两平台定时表 | 三个 `ci-pipeline.md`         |
| [common/tags.md](common/tags.md)                           | 5 标签契约、基座对齐门禁、单平台派生、digest、改名流程                              | 三个 `images-and-tags.md`     |
| [common/metadata.md](common/metadata.md)                   | 写入链路、文件与前缀、公共 key、体积算法、`unknown`、徽章地址                       | 三个 `metadata-and-badges.md` |
| [common/security-and-scan.md](common/security-and-scan.md) | 扫描能力、门禁语义、`.scanignore`、凭证、依赖节奏、报告渠道                         | 三个 `security-baseline.md`   |
| [common/mirrors.md](common/mirrors.md)                     | APK 源策略（CNB 腾讯云 / GitHub 官方）、替换命令、失效处置、信任面                  | 三个 `mirrors.md`             |
| [common/formatting.md](common/formatting.md)               | `make format` 七个目标、shfmt/markdownfmt/dockerfmt 配置、`FORMAT_STRICT`           | 三个 `formatting.md`          |

## 共用文档

- [CONTRIBUTING.md](../CONTRIBUTING.md) —— 贡献流程、硬性规则、PR 检查清单
- [SECURITY.md](../SECURITY.md) —— 支持范围、漏洞报告渠道、已知取舍
- [README.md](../README.md) —— 仓库总览：三个镜像一览、快速使用、仓库结构
- [cnb.md](cnb.md) —— CNB 平台层：内置变量与地址来源、事件矩阵、按钮/权限、imports、元数据、排错
- [github.md](github.md) —— GitHub Actions 与 GHCR：副本的目录与同步规则、触发矩阵、变量契约、与 CNB 的差异
- [github-action.md](github-action.md) —— 根目录 `action.yml` 的输入、原生执行模型、旧输入迁移与自测
- [cache-implementation.md](cache-implementation.md) —— 构建缓存实现：APK 索引指纹、registry 缓存、`CACHE` 开关与回滚

## 平台与流水线文档

两个平台的文档结构对称：平台层一篇（触发、地址、权限、元数据），流水线机制见 [common/ci-and-schedules.md](common/ci-and-schedules.md)，镜像专属步骤仍在各镜像分册里。

| 平台           | 平台层文档             | 镜像层文档                                                                                                                                           |
|----------------|------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------|
| CNB            | [cnb.md](cnb.md)       | [alpine/ci-pipeline.md](alpine/ci-pipeline.md)、[chromium/ci-pipeline.md](chromium/ci-pipeline.md)、[firefox/ci-pipeline.md](firefox/ci-pipeline.md) |
| GitHub Actions | [github.md](github.md) | 同上（镜像细节与平台无关，两份副本保持一致）                                                                                                         |
