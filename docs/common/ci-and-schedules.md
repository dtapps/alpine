# CI 与定时任务（全仓库共用）

> 三个镜像在两个平台上各有一条构建流水线，镜像层文档只讲「这次构建做了什么」；触发器、定时、基座先后、插件与权限这些公共机制集中在这里。

## 三条流水线与发布顺序

| 流水线               | 产物            | 基座                                           |
|----------------------|-----------------|------------------------------------------------|
| `build-alpine.yml`   | Alpine 基础镜像 | 官方 `alpine:${ALPINE_VERSION}`（默认 latest） |
| `build-chromium.yml` | Chromium 镜像   | 本仓库的 Alpine 基座，按 digest 钉住           |
| `build-firefox.yml`  | Firefox 镜像    | 本仓库的 Alpine 基座，按 digest 钉住           |

两条浏览器流水线不是并列关系：它们都消费 `build-alpine` 的产物。构建前按 `version` 选基座标签、解析出实际 Alpine 版本，再取 `<仓库 slug>:<实际版本>` 的 digest；取不到直接失败，**不会退回官方 `alpine`**。

因此三条定时任务必须保持先后：先产基座，再叠两个浏览器镜像，两条浏览器流水线错峰，避免多个多架构重任务同时跑。

## 定时时间表

| 平台           | Alpine          | Chromium        | Firefox         | 时区语义                                            |
|----------------|-----------------|-----------------|-----------------|-----------------------------------------------------|
| CNB            | `5 0 * * 1,3,5` | `5 1 * * 1,3,5` | `5 2 * * 1,3,5` | 每周一、三、五；crontab 按**北京时间**              |
| GitHub Actions | `5 0 * * *`     | `5 1 * * *`     | `5 2 * * *`     | 每天；cron 按 **UTC**，即北京时间 08:05/09:05/10:05 |

两个平台的触发频率不同：CNB 是每周一、三、五的北京 00:05 起跑，GitHub 是每天 UTC 00:05 起跑。两平台**不追求同一时刻**，各自只保证「基座 → Chromium → Firefox」的先后关系。改其中一条时，务必保持基座早于两个浏览器镜像，并给基座 manifest 推送留出至少 1 小时。

GitHub 侧的限制：

- `schedule` 只在**默认分支**上生效，且只跑该分支最新一次提交里的定义；
- fork 仓库的定时任务默认不启用，需要在 Actions 页手动开启；
- 仓库连续 60 天无提交时，GitHub 会自动停用定时任务。

## 构建入口

| 平台           | 手动入口                                 | 定时入口                                         |
|----------------|------------------------------------------|--------------------------------------------------|
| CNB            | 仓库页按钮，事件名 `web_trigger_build_*` | `.cnb/workflows/build-*.yml` 的 `main`           |
| GitHub Actions | `workflow_dispatch`（`gh workflow run`） | `.github/workflows/build-*.yml` 的 `on.schedule` |

两个平台的构建流水线都**不响应** `push` / `pull_request`：PR 不会触发镜像构建，改完 Dockerfile 需要手动触发或本地构建验证。

## CNB：include 与单文件锚点

`.cnb.yml` 只保留 `include`：三个本地构建 workflow + 六个远程 CI 模板（`sca` / `code-review` / `cnb-sechook` / `code-security-config` / `codewiki` / `knowledge-base`）。改 SCA 阈值不会碰到构建脚本。

每条构建流水线把 job 定义一次，手动与定时两个入口复用同一份 YAML 锚点：

```yaml
.build_firefox: &build_firefox
  name: build-firefox
  stages:
    - name: 构建并推送多架构镜像
      script: |
        source .cnb/scripts/build-firefox.sh

'**':
  web_trigger_build_firefox:
    - *build_firefox

main:
  'crontab: 5 2 * * 1,3,5':
    - *build_firefox
```

CNB 的锚点不能跨 `include` 文件，所以定时任务必须和按钮写在同一个 workflow 文件里。停用定时任务时把 `main:` 整段注释掉，只留注释会解析成 `null`，在 include 合并时覆盖其它 workflow 的同名键。

## 事件矩阵（非构建）

| 事件                                | 定义位置                                                         | 产物                                        |
|-------------------------------------|------------------------------------------------------------------|---------------------------------------------|
| `tag_push` / `web_trigger_codewiki` | `codewiki.yml`                                                   | Code Wiki                                   |
| `push`                              | `sca.yml`、`knowledge-base.yml`                                  | SCA 全量报告、知识库索引                    |
| `pull_request`                      | `code-review.yml`、`cnb-sechook.yml`、`code-security-config.yml` | PR 评审、扫描统计、扫描配置校验             |
| `pull_request.target`               | `sca.yml`                                                        | 增量扫描，`failOnSeverity: high` 时门禁失败 |
| `issue.open` / `issue.comment`      | `knowledge-base.yml`                                             | 知识库同步                                  |

`push` 在两个文件里各声明一次，两段互不依赖；`sca.yml` 的全量扫描在 push 上不设门禁（只留报告基线），PR 上才用 `failOnSeverity: high` 阻断。

## imports 与 source

三条构建流水线的 `imports` 完全一致，只引组织环境，**不引构建脚本**：

```yaml
imports:
  - https://cnb.cool/dtapp/envs/-/blob/main/docker.yml
  - https://cnb.cool/dtapp/envs/-/blob/main/npc.yml
```

`docker.yml` 提供构建环境变量，`npc.yml` 提供 `NPC_ENABLED`（控制构建评论是否发布）。凭证只以 `${CNB_TOKEN}`、`${CNB_TOKEN_USER_NAME}` 的形式出现在脚本里。

脚本必须留在仓库、由 stages `source`：

```sh
source .cnb/scripts/build-firefox.sh   # 正确：export 与 set-output 留在当前 shell
sh .cnb/scripts/build-firefox.sh       # 错误：状态随子进程消失
```

把脚本放进 `imports` 会被变量改写，`${...}` 变成带引号的字面量，CI 上表现为 `sed: can't read ...` 一类怪错。

## runner 与 docker 服务

```yaml
runner:
  tags: cnb:arch:amd64 # 或 cnb:arch:arm64:v8
services:
  - docker
```

CNB 的 `runner.tags` 只能配在 **Pipeline** 级（Stage / Job 不支持单独指定节点），所以原生双架构必须拆成三条并行 pipeline：

- `build-<镜像>-amd64`（`cnb:arch:amd64`）与 `build-<镜像>-arm64`（`cnb:arch:arm64:v8`，cpus 上限 16）各构建本机架构，只推 `<版本>-linux-<arch>`，成功后 `type: cnb:resolve` 各自的 key；
- `build-<镜像>-merge`（`cnb:arch:amd64`）用两个 `type: cnb:await` 等 key 就绪，再合并清单、冒烟、提升标签；
- 任一架构构建失败时 resolve 不执行，await 的死锁检测会让 merge 直接失败，移动标签不会动。

不要在脚本里 `docker buildx create --driver docker-container`：受限容器拉不起嵌套 buildkitd；`services: docker` 自带的 buildx 直接可用，单架构构建不需要 QEMU。

## stages 与 set-output

- `script:` 内联 shell，构建步骤用它；
- `image:` + `settings:` 给插件步骤用。

`##[set-output key=value]` 写出的值进入 stage 结果，供后续步骤和流水线界面读取。每个镜像的键带各自前缀：

| 镜像     | 输出的键                                                              |
|----------|-----------------------------------------------------------------------|
| Alpine   | `interior_version`、`image_version`、`image_digest`                   |
| Chromium | `chromium_image_version`、`chromium_version`、`chromium_image_digest` |
| Firefox  | `firefox_image_version`、`firefox_version`、`firefox_image_digest`    |

前缀保证同仓库多条流水线互相不覆盖。

## 插件职责

| 插件镜像                           | 出现位置                   | 职责与关键参数                                       |
|------------------------------------|----------------------------|------------------------------------------------------|
| `cnbcool/annotations:latest`       | 三条构建 workflow          | `type: ADD` + `fromJsonFile: .cnb/annotation-*.json` |
| `cnbcool/cnb-cli`                  | 三条构建 workflow          | `sh .cnb/scripts/announce-build.sh <镜像>`           |
| `cnbcool/codewiki:latest`          | `codewiki.yml`             | 生成 Code Wiki，`timeout: 3h`                        |
| `cnbcool/knowledge-base`           | `knowledge-base.yml`       | `include: '**/**.md'`、`issueSyncEnabled: true`      |
| `cnbcool/sca-vulnerability:latest` | `sca.yml`                  | 组件漏洞扫描，`scanMode: full/diff`、`publish: true` |
| `cnbcool/sca-license:latest`       | `sca.yml`                  | License 扫描                                         |
| `cnbcool/sca-sbom:latest`          | `sca.yml`                  | SBOM，`format: spdx`                                 |
| `cnbcool/code-review:latest`       | `code-review.yml`          | PR 上的 AI 评审                                      |
| `cnbcool/cnb-sechook`              | `cnb-sechook.yml`          | 汇总扫描结果与敏感信息统计                           |
| `cnbcool/code-security-config`     | `code-security-config.yml` | `args: [validate]`，校验扫描配置合法                 |

插件多数只有 `:latest`，升级不受本仓库控制；脚本侧的对策是固定元数据 key 结构 + 冒烟核对 OCI 标签。

## 手动按钮

`.cnb/web_trigger.yml` 的 `branch.buttons` 固定字段：`name`、`description`、`event`、`permissions.roles`，可选 `inputs`。

| 按钮               | event                        | 输入                                                |
|--------------------|------------------------------|-----------------------------------------------------|
| 打包 Alpine 镜像   | `web_trigger_build_alpine`   | `version`（留空 = 跟随 `alpine:latest`）            |
| 打包 Chromium 镜像 | `web_trigger_build_chromium` | `version`（Alpine 版本）、`expected_chromium_major` |
| 打包 Firefox 镜像  | `web_trigger_build_firefox`  | `version`（Alpine 版本）、`expected_firefox_major`  |
| 生成 Code Wiki     | `web_trigger_codewiki`       | 无                                                  |

`event` 与 workflow 事件键必须逐字一致，否则点按钮不会产生流水线；`inputs` 的 key 直接变成脚本读到的小写变量。

## GitHub 侧的平台胶水

| 项      | 做法                                                                                                                              |
|---------|-----------------------------------------------------------------------------------------------------------------------------------|
| 触发器  | `schedule` + `workflow_dispatch`，其余事件不构建                                                                                  |
| 并发    | 同一 `concurrency.group`（`image-build-${github.ref}`）；`cancel-in-progress: false` + `queue: max`，串行排队不取消正在运行的构建 |
| 权限    | `contents: read` + `packages: write`（`GITHUB_TOKEN`）                                                                            |
| Runner  | `ubuntu-26.04`（amd64）+ `ubuntu-26.04-arm`（arm64）两个原生 job 并行，不用 QEMU；`merge` job 合并清单、冒烟、提升标签            |
| builder | `docker/setup-buildx-action` 创建 docker-container driver                                                                         |
| 磁盘    | 构建 job 先跑 `sh .github/scripts/prepare.sh` 释放预装 SDK                                                                        |
| 缓存    | registry 缓存 `<镜像>:buildcache-<arch>`，按 APK 索引指纹失效                                                                     |
| 元数据  | `.github/annotation-*.json` → Step Summary + artifact（保留 30 天）                                                               |

GitHub 的 `cron` 只认 UTC：直接写 UTC 时间 `5 0` / `5 1` / `5 2`，不要按北京时间换算（写成 16/17/18 会在 UTC 下午才跑）。

## 新增或修改流水线

1. 新增镜像：新建 `.cnb/workflows/build-<镜像>.yml` 与 `.github/workflows/build-<镜像>.yml`，并在 `.cnb.yml` 的 `include` 里加一行；
2. 定时任务只写在默认分支的 `main` 下，保留与按钮共用锚点；
3. 按钮加进 `.cnb/web_trigger.yml`，`event` 与 workflow 键逐字一致；
4. `imports` 只放 `docker.yml` + `npc.yml`，脚本留在仓库里 `source`；
5. 元数据文件、set-output 键、镜像地址都带镜像前缀，避免互相覆盖；
6. 改完先本地构建或手动触发一次验证，再合并；提交前跑 `make format`。

## 通用失败表

| 症状                                  | 常见原因                                                           | 先看哪里                           |
|---------------------------------------|--------------------------------------------------------------------|------------------------------------|
| 点按钮没有流水线产生                  | `event` 与 workflow 键不一致，或文件不在 `include` 里              | 按钮定义、`.cnb.yml`               |
| 脚本报 version 非法                   | 填了浏览器版本号或非 Alpine 版本号                                 | 构建日志第一行                     |
| `找不到基座 <仓库 slug>:<version>`    | 基座标签不存在，或基座 manifest 还没推完                           | 先跑 build-alpine                  |
| `FROM` 拉不到基础镜像                 | 基座引用无效；本地可能 Docker Hub 没有该 tag                       | 构建日志的 `FROM` 行               |
| buildx bootstrap 失败                 | 脚本里自建了 docker-container builder                              | buildx 自检段                      |
| 单平台标签缺失                        | 对应架构的 build pipeline 失败或没跑，merge 找不到 `-linux-<arch>` | 该架构 build pipeline 的日志       |
| merge 停在「等待 amd64 / arm64 镜像」 | 对应架构没执行 `cnb:resolve`，死锁检测随后让 merge 失败            | 两个 build pipeline 日志           |
| 定时任务不生效                        | CNB 没挂在 `main`；GitHub 不是默认分支或仓库 60 天无提交           | workflow 的 `main` / `on.schedule` |
| `latest` 没前进                       | 冒烟失败，脚本在提升前退出                                         | 冒烟断言输出                       |

## 相关文档

- [CNB 平台层](../cnb.md)
- [GitHub Actions 与 GHCR](../github.md)
- [镜像与标签](tags.md)
- [元数据与徽章](metadata.md)
- [扫描与安全基线](security-and-scan.md)
- [缓存实现](../cache-implementation.md)
