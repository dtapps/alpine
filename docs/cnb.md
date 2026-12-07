# CNB 流水线（平台层）

> 和 [GitHub Actions 与 GHCR](github.md) 对称的一篇：讲 CNB 侧怎么触发、镜像地址从哪来、元数据怎么落地、与 GitHub 侧差在哪。镜像自己的流水线细节（每个事件做什么、插件参数、冒烟断言）仍在 [Alpine CI 流水线](alpine/ci-pipeline.md)、[Chromium CI 流水线](chromium/ci-pipeline.md) 与 [Firefox CI 流水线](firefox/ci-pipeline.md)。

## 目录与职责

| 路径                             | 职责                                                                                 |
|----------------------------------|--------------------------------------------------------------------------------------|
| `.cnb.yml`                       | `include` 列表                                                                       |
| `.cnb/workflows/`                | 一个事件一组职责：构建、扫描、评审、文档生成、知识库                                 |
| `.cnb/docker/`                   | CNB 侧的 Dockerfile（alpine / chromium / firefox / headless）                        |
| `.cnb/scripts/`                  | CNB 侧的构建脚本（解析版本、原生单架构构建、合并清单、冒烟、写元数据）与构建公告脚本 |
| `.cnb/scripts/announce-build.sh` | 构建记录 Issue：刷新正文、版本变化时评论并 @构建播报员，周一 / 1 号另发周/月总结     |
| `.cnb/web_trigger.yml`           | 手动按钮、权限、输入项                                                               |
| `.cnb/annotation.json`           | Alpine 基础镜像的元数据（`.gitignore` 已排除），由 annotation 插件读取               |
| `.cnb/annotation-chromium.json`  | Chromium 镜像的元数据，同上                                                          |
| `.cnb/annotation-firefox.json`   | Firefox 镜像的元数据，同上                                                           |
| `.cnb/security/`                 | 代码扫描配置                                                                         |

GitHub 侧有一份对应的副本（`.github/`），两边不互相引用，见文末「两份副本的同步」。

## 镜像地址不是写死的

CNB 在构建环境里注入了一组内置变量（[官方文档](https://docs.cnb.cool/zh/build/build-in-env.md)），脚本据此拼出镜像名，所以改仓库名、换命名空间、fork 之后都不需要改脚本：

| 变量                      | 用途                                        |
|---------------------------|---------------------------------------------|
| `CNB_DOCKER_REGISTRY`     | registry 主机（本仓库是 `docker.cnb.cool`） |
| `CNB_REPO_SLUG_LOWERCASE` | 仓库路径（本仓库是 `dtapp/alpine`，全小写） |
| `CNB_TOKEN_USER_NAME`     | `docker login` 用户名                       |
| `CNB_TOKEN`               | `docker login` 密码                         |
| `CNB_COMMIT`              | 写进 OCI `revision` 标签                    |

拼装规则（`.cnb/scripts/build-alpine.sh`）：

```sh
IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}"          # Alpine 基础镜像
IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}/chromium" # Chromium 镜像
IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}/firefox"  # Firefox 镜像
```

所以本篇、[README](../README.md) 与各分册里出现的 `docker.cnb.cool/dtapp/alpine` 只是**本仓库当前的实际值**，不是脚本里写死的常量。GitHub 侧同理：`ghcr.io` + `GITHUB_REPOSITORY`（转小写），见 [GitHub Actions 与 GHCR](github.md)。

## 触发矩阵

| 事件                                                     | 定义位置                                                                | 产物                                                                                                                                  |
|----------------------------------------------------------|-------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------|
| `web_trigger_build_alpine`                               | `.cnb/workflows/build-alpine.yml`                                       | 三条 pipeline 并行：原生 amd64 / arm64 各推 `<版本>-linux-<arch>` → merge 合成多架构 `<版本>` → 冒烟 → 提升 `latest` / `<minor>`      |
| `web_trigger_build_chromium`                             | `.cnb/workflows/build-chromium.yml`                                     | 选本仓库基座标签并解析实际版本与 digest → 原生双架构构建 → merge 合成 → 冒烟 + OCI 校验 → 提升 minor / latest，推到 `<repo>/chromium` |
| `web_trigger_build_firefox`                              | `.cnb/workflows/build-firefox.yml`                                      | 同上，推 `<repo>/firefox`；冒烟为 `firefox --version` + 本地页面截图                                                                  |
| `'crontab: 5 0 * * 1,3,5'`                               | `.cnb/workflows/build-alpine.yml` 的 `main`                             | 同 Alpine 手动构建；每周一、三、五执行，定时任务不传 `version`，走 Dockerfile 默认的 `alpine:latest`                                  |
| `'crontab: 5 1 * * 1,3,5'`                               | `.cnb/workflows/build-chromium.yml` 的 `main`                           | 同 Chromium 手动构建；排在 `00:05` 基座之后 1 小时，取当天基座 `latest`                                                               |
| `'crontab: 5 2 * * 1,3,5'`                               | `.cnb/workflows/build-firefox.yml` 的 `main`                            | 同 Firefox 手动构建；排在 `00:05` 基座之后 2 小时，与 Chromium 错峰                                                                   |
| `push`                                                   | `.cnb/workflows/{sca,knowledge-base}.yml`                               | SCA 报告、知识库索引；SCA 扫描结果会推企业微信 / 飞书 / 钉钉，见[扫描与评审结果的 IM 通知](#扫描与评审结果的-im-通知)                 |
| `tag_push`                                               | `.cnb/workflows/knowledge-base.yml`                                     | 知识库索引                                                                                                                            |
| `issue.open` / `close` / `reopen` / `update` / `comment` | `.cnb/workflows/knowledge-base.yml`                                     | 增量更新知识库（`knowledge:update`），让 Issue 的标题 / 正文 / 标签 / 评论同步进知识库，见下文[知识库](#知识库与-issue-同步)          |
| `pull_request.target`                                    | `.cnb/workflows/{sca,code-review,cnb-sechook,code-security-config}.yml` | 增量扫描、PR 评论、敏感信息统计、配置校验，结果同样推 IM（同上）                                                                      |
| `tag_push` / `web_trigger_codewiki`                      | `.cnb/workflows/codewiki.yml`                                           | Code Wiki                                                                                                                             |

定时任务只在 `main` 顶层键下声明，所以只对默认分支生效；时间按 `Asia/Shanghai` 解释（cron 表达式里直接写北京时间）。CNB 侧为**每周一、三、五**（cron 的 day-of-week 字段写 `1,3,5`），GitHub 侧仍是每天，两边不再追求同一时刻。定时任务与手动按钮写在同一份 `build-*.yml` 里，用单文件 YAML 锚点复用同一份 job 定义（CNB 的锚点不能跨 `include` 文件）。

每个构建事件实际起**三条并行 pipeline**（CNB 的 `runner.tags` 只能配在 pipeline 级，Stage / Job 不支持单独指定节点，所以原生双架构只能拆成三条）：

1. `build-<镜像>-amd64`（`cnb:arch:amd64`）与 `build-<镜像>-arm64`（`cnb:arch:arm64:v8`，cpus 上限 16）各在自己的原生 Runner 上构建，只推 `<alpine 版本>-linux-<arch>`；两条 pipeline 的 registry 缓存按架构分开写；
2. 两个 build 成功后分别执行 `type: cnb:resolve`（key 各一个），通知 merge；
3. `build-<镜像>-merge`（`cnb:arch:amd64`）用两个 `type: cnb:await` 等 key 就绪，把两份单架构清单拼成一个多架构清单、写成 `<alpine 版本>`，在 amd64 上冒烟，通过后才提升 `<major.minor>` / `latest`。

任一架构构建失败时对应的 `resolve` 不会执行，await 的死锁检测会让 merge 直接失败，移动标签不会动。合并的清单由脚本直接 `PUT /v2/<repo>/manifests/<tag>`（CNB 制品库不支持 `docker buildx imagetools create`，见[缓存实现](cache-implementation.md)与[Alpine 构建](alpine/build.md)）。

每个镜像的 merge pipeline 最后一个 stage 调用 `.cnb/scripts/announce-build.sh <image>`（两条 build pipeline 不调用）：在固定的 Issue 上刷新当前版本，版本号或软件包版本变化时追加评论并 @构建播报员，周一 / 每月 1 号另发周总结 / 月总结，由 NPC 整理成使用者可读的说明（见下方[构建记录 Issue](#构建记录-issue)）。

## 按钮、权限与输入

`.cnb/web_trigger.yml` 定义手动入口，`event` 必须与 workflow 文件里的事件键逐字一致，否则按钮点下去不会产生流水线：

| 按钮                                       | event                        | 权限                       | 输入                                                              |
|--------------------------------------------|------------------------------|----------------------------|-------------------------------------------------------------------|
| 打包 Alpine 镜像（多架构 amd64 + arm64）   | `web_trigger_build_alpine`   | owner / master / developer | `version`：留空 = 跟随 `alpine:latest`                            |
| 打包 Chromium 镜像（多架构 amd64 + arm64） | `web_trigger_build_chromium` | owner / master / developer | `version`（Alpine 版本，也是基座标签）、`expected_chromium_major` |
| 生成 Code Wiki                             | `web_trigger_codewiki`       | owner / master / developer | 无                                                                |

输入值的白名单校验在脚本里：Alpine 侧 `version` 接受 `latest` / `3.25` / `3.25.1` / `3.25.1@sha256:…`；Chromium 侧只接受 `latest` / `3.25` / `3.25.1`（它要用版本号去找同名基座标签，不接受上游 digest），且产物标签用解析出的实际版本。按钮上写错不会跑一半才失败。

## imports 与凭证

两条构建流水线都 `imports` 组织的 `https://cnb.cool/dtapp/envs/-/blob/main/docker.yml`，它提供上面那组 `CNB_*` 变量；同时还导入 `https://cnb.cool/dtapp/envs/-/blob/main/npc.yml`，它提供 `NPC_ENABLED`，是构建公告的总开关：不是 `true` 时「发布构建评论」stage 的 `if` 直接跳过，脚本本身不用改（见[构建记录 Issue](#构建记录-issue)）。两者都是**可变引用**：上游改了 `main`，下一次构建就跟着变；仓库里因此不存任何凭证，直接用组织密钥仓库注入的 `CNB_TOKEN` / `CNB_TOKEN_USER_NAME`。

不要把 `.cnb/scripts/*.sh` 放进 `imports`：imports 会做变量处理，脚本里的 `${...}` 会被改写成字面量。脚本在仓库里，由流水线的 `source` 直接执行。

## 元数据与徽章

构建脚本把本次产物的 digest、版本、体积写到元数据文件，`cnbcool/annotations` 插件以 `type: ADD` + `fromJsonFile` 写进 commit annotation，README 徽章从 `/-/badge/annotation/commit/latest/{key}` 读取。Alpine 写 `.cnb/annotation.json`、Chromium 写 `.cnb/annotation-chromium.json`、Firefox 写 `.cnb/annotation-firefox.json`（文件名与 GitHub 侧一致，三个镜像各写各的，互不覆盖）。键分三组：Alpine 用 `image_*`，Chromium 用 `chromium_*`，Firefox 用 `firefox_*` 前缀，避免同一个 commit 上互相覆盖。

软件包版本明细也在元数据里：Alpine 的 `apk_versions` 记录全部已装包，Chromium 的 `chromium_apk_versions` 只记录关键包（浏览器本体、显式安装项与安全敏感的传递依赖）。两者都是单行、空格分隔的 `name=version`，构建公告拿它做版本 diff；Chromium 的依赖闭包有 180+ 个包，全量记录会把评论淹没。

## 构建记录 Issue

每个镜像一条常驻 Issue（标题固定为 `[镜像] alpine 构建记录` / `[镜像] chromium 构建记录`），由构建流水线最后一个 stage 调用 `.cnb/scripts/announce-build.sh <alpine|chromium>` 维护；该 stage 带 `if` 条件，NPC 没开时整个 stage 不跑：

- 每次成功构建更新正文里的「当前版本」：镜像、版本号、软件包清单、摘要、体积与最近构建时间（按 Asia/Shanghai 展示）；
- 版本号或软件包版本有变化时追加一条评论，评论开头 @构建播报员（本仓库 `.cnb/settings.yml` 的 `npc.roles` 自定义角色，触发格式 `@dtapp/alpine(构建播报员)`），让它根据变更清单与 annotation 整理一份面向使用者的说明并作为评论发回；没有变化就不发，避免每次刷「无变化」；
- 周一额外发一条周总结，每月 1 号额外发一条月总结（两者重合时合并成一条），总结「上一个星期 / 上一个月」的版本变化；基线是上一次同类总结评论顶部的 `<!-- build-summary-state:... -->` 标记，首次总结只记录当前版本建立基线，当天已发过则跳过，重跑幂等；
- 总结与常规评论互不影响：版本没变的日子，周一 / 1 号照样发总结；
- 上一次状态记在评论开头的 `<!-- build-announce-state:... -->` 标记里，重跑不会重复评论，也不需要额外的状态文件；
- `NPC_ENABLED` 由流水线 `imports` 的 `npc.yml` 注入，「发布构建评论」stage 的 `if` 判断它是否为 `true`；不是就不跑这个 stage——不建 Issue、不刷正文、不发任何评论，自然也不会触发 NPC。要停掉公告改密钥即可，不用动脚本；
- 正文与评论里的构建时间按 Asia/Shanghai 展示，与 cron 的时区一致；annotation 里的 `built_at` 仍是 UTC，便于跨平台对照（GitHub 侧没有公告脚本，元数据保持 UTC）；
- 首次运行会自动创建 Issue 与 `构建记录` 标签（标签已存在时忽略创建报错）；
- stage 用 `cnbcool/cnb-cli` 镜像的 `cnb` 命令，依赖 CNB 注入的 `CNB_TOKEN` / `CNB_REPO_SLUG`；设了 `allowFailure: true`，公告失败不会把已经成功的镜像构建标红。

为什么每个镜像一条而不是每次构建一条：两条常驻 Issue 就能装下全部历史（评论按时间倒序），Issue 列表不会每天多出两条；版本没变的日子不发常规评论，只在周一 / 每月 1 号发总结。

## 扫描与评审结果的 IM 通知

SCA 扫描、代码评审、敏感信息扫描（sechook）三条流水线在跑完后，会把结果正文推到企业微信 / 飞书 / 钉钉三个群机器人。正文由仓库里的 `scripts/ci/render-ci-notice.sh` 统一生成（早先内嵌在各 workflow 的 YAML heredoc 里，收口成一份 POSIX sh 实现）：

| 子命令                            | 数据来源                                                                   |
|-----------------------------------|----------------------------------------------------------------------------|
| `sechook [输出.md]`               | `cnbcool/cnb-sechook` 写出的 `sec_overview.md`（完整扫描报告）             |
| `review [输出.md]`                | `cnbcool/code-review` 写出的 `code_review.json`（status + issues）         |
| `sca full` / `sca diff [输出.md]` | 通过 CNB OpenAPI 读 Commit Annotation 的 `sca.<capability>.<mode>.<field>` |

正文分两份、按机器人能力切换链接写法：

- `<name>_notice.md`：markdown 版，「查看详情」是 `[查看详情](URL)` 超链接 → 给**企业微信**（`fromFile`）与**钉钉**（`content`）；
- `<name>_notice_feishu.json` + `*_notice.txt`：飞书版，URL 裸写（飞书客户端自动识别成链接）→ 给**飞书**（`msg_type: post`，`filepath`）。

正文头信息共用一段：标题 + 时间 + 仓库 + PR 上下文（`CNB_PULL_REQUEST_TITLE` / `CNB_PULL_REQUEST_PROPOSER`，非 PR 触发时留空）+ 查看详情链接（`CNB_EVENT_URL`）。构建时间取 `CNB_BUILD_START_TIME`（UTC），脚本里归一化成 epoch 再 +8h 转北京时间展示，避开 GNU / BSD `date` 的时区语义差异。

几个刻意的设计：

- **通知跑在 `endStages`**：即使扫描门禁失败（stage 返回非零），通知仍会执行；且 `endStages` 自身失败不影响流水线状态。
- **三个通知 stage 都 `allowFailure: true`**：某个机器人 webhook 挂了不会把已经跑完的扫描标红。
- **正文经 `set-output`（base64）导出**：避免多行 markdown 被逐行解析成多个变量。
- **凭证不进仓库**：三个机器人的 webhook / secret（`WECOM_BOT_WEBHOOK` / `FEISHU_BOT_WEBHOOK` / `DINGTALK_BOT_WEBHOOK` + `DINGTALK_BOT_SECRET`）由组织密钥仓库 `imports` 注入（`.cnb/workflows/*.yml` 顶部的 `imports: …/webhook.yml`），与构建凭证那组 `CNB_*` 分开管理。
- **依赖镜像**：渲染脚本跑在 `docker.cnb.cool/dtapp/alpine:latest`（已预装 `jq` / `curl` / `coreutils` / `tzdata`）。

## 知识库与 Issue 同步

`.cnb/workflows/knowledge-base.yml` 用 `cnbcool/knowledge-base` 把仓库里所有 `**/**.md` 建成可检索知识库。除 `push` / `tag_push` 全量重建外，还开了 `issueSyncEnabled: true`，在 `issue.open` / `close` / `reopen` / `update` / `comment` 五个事件上跑 `knowledge:update` 增量同步——Issue 的标题、正文、标签、处理人、评论也会进知识库，问答时能命中历史 Issue。

所有 stage 都设 `allowFailure: true` 与 `ignoreProcessFailures: true`：知识库构建失败不影响其它流水线，文档处理异常也只跳过、不阻断。

## 与 GitHub 侧的差异

| 维度     | CNB                                                                     | GitHub Actions                                                                                  |
|----------|-------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------|
| 地址来源 | `CNB_DOCKER_REGISTRY` + `CNB_REPO_SLUG_LOWERCASE`                       | `ghcr.io` + `GITHUB_REPOSITORY`（小写）                                                         |
| 登录凭证 | `CNB_TOKEN` / `CNB_TOKEN_USER_NAME`（组织密钥仓库 imports）             | `secrets.GITHUB_TOKEN`（Actions 临时签发）                                                      |
| builder  | `services: docker` 自带 buildx，每条 pipeline 只构建本机架构            | `docker/setup-buildx-action` 现装，amd64 / arm64 两个原生 Runner 并行                           |
| arm64    | `cnb:arch:arm64:v8` 原生 Runner，不用 QEMU；merge pipeline 合并两份清单 | `ubuntu-26.04-arm` 原生 Runner，不用 QEMU；merge job 合并两个架构的清单                         |
| 缓存     | 按架构拆成 `<镜像>:buildcache-<arch>`，避免并行 pipeline 互相覆盖       | 按架构拆成 `<镜像>:buildcache-<arch>`，避免并行 job 互相覆盖                                    |
| 定时任务 | `main` 下 `crontab`，每周一、三、五北京时间 00:05 / 01:05 / 02:05       | `on.schedule`，每天 UTC 00:05 / 01:05 / 02:05（= 北京时间 08:05 / 09:05 / 10:05，**不同时刻**） |
| 元数据   | `.cnb/annotation*.json` → commit annotation → 徽章                      | `.github/annotation*.json` → Step Summary + artifact                                            |
| 手动入口 | `web_trigger.yml` 按钮 + 输入项                                         | `workflow_dispatch` + inputs                                                                    |

标签契约两边一致（`<alpine 版本>` / `<major.minor>` / `latest` + `-linux-{arch}` 单架构标签），但各自构建、digest 不通用。

## 两份副本的同步

`.cnb/`、`.github/` 是**有意复制**的两份实现：平台胶水（变量来源、缓存、元数据落地、触发器）各自维护；镜像内容、标签规则、冒烟断言**必须两边一起改**（见 [CONTRIBUTING](../CONTRIBUTING.md) 硬性规则）。少改一侧会让两个 registry 推出不同内容的同名标签。

## 排错入口

| 症状                                  | 常见原因                                                                               | 先看哪里                                             |
|---------------------------------------|----------------------------------------------------------------------------------------|------------------------------------------------------|
| 点按钮没有任何流水线产生              | `web_trigger.yml` 的 `event` 与 workflow 事件键不一致，或文件没进 `include`            | 按钮定义、`.cnb.yml` 的 `include`                    |
| 脚本报 version 非法                   | 输入不是 `latest` / `3.25` / `3.25.1`（Chromium 侧不接受 digest）                      | 白名单校验的报错输出                                 |
| `sed: can't read "${DOCKERFILE…}"`    | 脚本被当成 import 处理，`${...}` 被改写                                                | `.cnb.yml` 的 `imports` 列表                         |
| 冒烟失败、`latest` 没更新             | 基座版本前缀、时区、源行数、命令缺失、OCI 标签不符                                     | 冒烟步骤的断言输出                                   |
| Chromium 报「找不到基座」             | 基座标签不存在，或 `version` 指向尚未构建的版本                                        | 先跑 Alpine 流水线，确认 `<repo>:<alpine 版本>` 存在 |
| 徽章显示 `unknown`                    | 元数据解析失败（体积记 `-1`）或 digest 未取到                                          | 日志里的「体积解析失败」行                           |
| 构建记录 Issue 没有新评论             | 常规评论要版本 / 软件包有变化；周/月总结只在周一 / 1 号发；或 `cnb` 命令无 Issue 权限  | 最后一个 stage 日志、`.cnb/settings.yml` 的 npc 导入 |
| 构建 Issue 完全没动静                 | `npc.yml` 未导入或 `NPC_ENABLED` 不是 `true`，stage 的 `if` 把它跳过了                 | `build-*.yml` 的 `if`、`npc.yml` 导入                |
| IM 通知没发出来                       | webhook / secret 未注入（`WECOM_` / `FEISHU_` / `DINGTALK_` 变量为空），或渲染脚本报错 | `endStages` 里渲染 step 与对应机器人 step 的日志     |
| 定时任务不生效                        | 定时任务只在 `main` 顶层键下声明，或仓库 60 天无活动被平台停用                         | `.cnb/workflows/build-*.yml`、平台设置               |
| merge 停在「等待 amd64 / arm64 镜像」 | 对应架构的 build pipeline 失败或没跑，`cnb:resolve` 未执行；死锁检测随后让 merge 失败  | 对应 `build-<镜像>-<arch>` pipeline 的日志           |
| merge 报「找不到 …-linux-amd64」      | 两个 build 解析出的基座版本不一致（`alpine:latest` 恰好在两次解析之间换版）            | 三个 pipeline 日志里的 `STAMP` / `基座` 行           |

## 相关文档

- [GitHub Actions 与 GHCR](github.md)
- [Alpine CI 流水线](alpine/ci-pipeline.md)
- [Chromium CI 流水线](chromium/ci-pipeline.md)
- [贡献指南](../CONTRIBUTING.md)
- [CNB 内置环境变量（官方）](https://docs.cnb.cool/zh/build/build-in-env.md)
