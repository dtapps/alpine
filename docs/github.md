# GitHub Actions 与 GHCR

> 两个平台各自维护一份 Dockerfile 与构建脚本（有意复制，不互相引用）：CNB 推 `docker.cnb.cool`，GitHub Actions 推 `ghcr.io`。本篇讲 GitHub 侧的目录、触发方式、镜像地址、变量契约与已知差异；另一个平台的平台层说明见 [CNB 流水线](cnb.md)，跨镜像共用的流水线机制见 [CI 与定时任务（共享）](common/ci-and-schedules.md)，各镜像的步骤细节见 [Alpine](alpine/ci-pipeline.md) / [Chromium](chromium/ci-pipeline.md) / [Firefox](firefox/ci-pipeline.md) 的 ci-pipeline。

## 设计前提：两份副本，各自演进

GitHub 侧不 `source` CNB 的脚本，也不与 CNB 共用 Dockerfile。两个平台各有一份完整实现：

| 职责        | CNB 侧                                                                  | GitHub 侧                                                                  |
|-------------|-------------------------------------------------------------------------|----------------------------------------------------------------------------|
| Dockerfile  | `.cnb/docker/Dockerfile.alpine`                                         | `.github/docker/Dockerfile.alpine`                                         |
|             | `.cnb/docker/Dockerfile.chromium`、`Dockerfile.headless`                | `.github/docker/Dockerfile.chromium`、`Dockerfile.headless`                |
|             | `.cnb/docker/Dockerfile.firefox`                                        | `.github/docker/Dockerfile.firefox`                                        |
| 构建脚本    | `.cnb/scripts/build-alpine.sh`、`build-chromium.sh`、`build-firefox.sh` | `.github/scripts/build-alpine.sh`、`build-chromium.sh`、`build-firefox.sh` |
| Runner 准备 | 专用 runner，无需清理                                                   | `.github/scripts/prepare.sh`（构建前释放预装 SDK 的磁盘）                  |
| 流水线      | `.cnb.yml` + `.cnb/workflows/`                                          | `.github/workflows/`                                                       |
| 元数据      | `.cnb/annotation*.json` → commit annotation → 徽章                      | `.github/annotation*.json` → Step Summary + artifact                       |

复制而不是共用的原因：两侧的标签规则、冒烟断言是同构的，但**平台胶水不同**——CNB 读 `CNB_*` 变量、用 `##[set-output]`、写 commit annotation、注释里还有「imports 改写」这类历史约束；GitHub 读 Actions 上下文、写 Step Summary/artifact、凭证与触发方式也不同。共用意味着任何一侧改平台细节都要考虑另一侧，也会把 CNB 的历史包袱带进 GitHub（反过来同样）。

代价只有一条，且是硬性规则：**改镜像内容、标签规则、冒烟断言时，两份都要改**（见 [CONTRIBUTING](../CONTRIBUTING.md) 硬性规则）。改平台胶水（触发器、缓存、元数据落地）则只改自己那一份。

## 构建方式：两个原生 Runner + merge

三个镜像的 workflow 都拆成两个阶段，用原生 Runner 各建一个架构，不再用 QEMU 跨架构模拟：

| job             | runner             | 做什么                                                                               |
|-----------------|--------------------|--------------------------------------------------------------------------------------|
| `build (amd64)` | `ubuntu-26.04`     | 原生构建并推送 `<版本>-linux-amd64`                                                  |
| `build (arm64)` | `ubuntu-26.04-arm` | 原生构建并推送 `<版本>-linux-arm64`                                                  |
| `merge`         | `ubuntu-26.04`     | 合并两个单架构清单为多架构 `<版本>`、冒烟、提升 `<major.minor>` / `latest`、写元数据 |

两个 build job 并行、互不等待（`fail-fast: false`），构建前都调用 `.github/scripts/prepare.sh` 释放预装 SDK，层缓存按架构拆成 `<镜像>:buildcache-<arch>`，避免并行写同一个标签互相覆盖。merge 通过 `needs: build` 等两个架构都完成；冒烟只跑 amd64 一次，失败时 `<major.minor>` / `latest` 不提升（多架构 `<版本>` 已在合并后写入）。

脚本侧用 `STAGE=build` / `STAGE=merge` 区分：build 阶段只推 `<版本>-linux-<arch>` 就退出，merge 阶段不再构建，只合并、验证、提升与写元数据。

## 镜像地址

| 镜像                             | GHCR 地址                        | 对应 CNB 地址                           |
|----------------------------------|----------------------------------|-----------------------------------------|
| Alpine 基础镜像                  | `ghcr.io/dtapps/alpine`          | `docker.cnb.cool/dtapp/alpine`          |
| Alpine + Chromium 无头浏览器镜像 | `ghcr.io/dtapps/alpine/chromium` | `docker.cnb.cool/dtapp/alpine/chromium` |
| Alpine + Firefox 无头浏览器镜像  | `ghcr.io/dtapps/alpine/firefox`  | `docker.cnb.cool/dtapp/alpine/firefox`  |

上表里的字面量只是**本仓库当前的实际值**，脚本里没有写死：GitHub 侧和 CNB 侧一样从平台内置变量派生。

| 变量            | 来源                                                                                       | 作用                  |
|-----------------|--------------------------------------------------------------------------------------------|-----------------------|
| `IMAGE`         | `ghcr.io` + `GITHUB_REPOSITORY`（转小写）；chromium / firefox 再加 `/chromium`、`/firefox` | 目标镜像全名          |
| `REGISTRY_USER` | `GITHUB_ACTOR`                                                                             | `docker login` 用户名 |
| `REVISION`      | `GITHUB_SHA`                                                                               | OCI `revision`        |
| `IMAGE_SOURCE`  | `https://github.com/<GITHUB_REPOSITORY>`                                                   | OCI `source` / `url`  |

所以 fork 后自动推到 `ghcr.io/<你的账号>/alpine`，rename 仓库也不需要改代码；CNB 侧同理由 `CNB_DOCKER_REGISTRY` + `CNB_REPO_SLUG_LOWERCASE` 拼出（见 [CNB 流水线](cnb.md#镜像地址不是写死的)）。Chromium 与 Firefox 挂在 `/chromium`、`/firefox` 子路径下，与基础镜像的标签空间互不覆盖——这是 GHCR 支持的嵌套包名。

```bash
# 基础镜像
docker run --rm -it ghcr.io/dtapps/alpine:latest sh

# Chromium（与 Alpine 基座同一套 5 标签契约）
docker run --rm ghcr.io/dtapps/alpine/chromium:latest chromium --version

# Firefox
docker run --rm ghcr.io/dtapps/alpine/firefox:latest firefox --version
```

标签契约与 CNB 完全一致：`<alpine 版本>`、`<major.minor>`、`latest`，加上 `<alpine 版本>-linux-{amd64,arm64}` 单架构形式，详见 [标签契约](common/tags.md) 与各镜像的 `images-and-tags.md`。`-cjk` / `-headless` 不再发布，需要时用 `WITH_CJK=1` / `Dockerfile.headless` 自行派生。

GitHub 侧浏览器镜像的基座就是这里产出的 `ghcr.io/<owner>/<repo>`：`build-chromium.sh` / `build-firefox.sh` 按 `version` 找到同名基座标签，再用 `imagetools inspect` 取 digest 钉进构建。所以两个平台都只解析**自己 registry 里**的基座，**digest 不通用**，不要跨平台比对；fork 后浏览器镜像找的也是 fork 自己 namespace 下的基座，不会借用 `dtapps` 的产物。

## 仓库自带的 composite action

根目录的 [`action.yml`](../action.yml) 是本仓库对外的另一个入口：`uses: dtapps/alpine@<ref>`。它是**纯 composite action**，在原生 runner 上跑 `command`、把 `env` 输入写进 `GITHUB_ENV`、按需上传 artifact；不拉 GHCR 镜像、不起容器、不调用 `docker run`，也不装系统依赖。它与上面的三条构建 workflow 无关，也不消费 `/chromium`、`/firefox` 标签——需要那套环境时仍用 `docker run` 或 workflow 的 `container:`。

输入契约、旧输入（`image*` / `container-shell`）迁移与自测方式见 [GitHub Action：alpine-run](github-action.md)。改 action 不需要同步 `.cnb/`，它不是那两份构建副本之一。

## 触发矩阵

| 事件                | build-alpine.yml | build-chromium.yml                        | build-firefox.yml                        | 行为                                                                                                                                  |
|---------------------|------------------|-------------------------------------------|------------------------------------------|---------------------------------------------------------------------------------------------------------------------------------------|
| `schedule`          | 每天 `00:05 UTC` | 每天 `01:05 UTC`                          | 每天 `02:05 UTC`                         | 跟随上游重建；两个浏览器镜像都排在基座之后（00:05 → 01:05 → 02:05 UTC）。与 CNB 的北京 00:05/01:05/02:05 **不是同一时刻**，只保证顺序 |
| `workflow_dispatch` | 输入 `version`   | 输入 `version`、`expected_chromium_major` | 输入 `version`、`expected_firefox_major` | 手动构建，输入语义与 CNB 按钮完全一致；`version` 选的是 GHCR 上已有的基座标签                                                         |

三个 workflow 用同一个 `concurrency.group`（`image-build-${{ github.ref }}`）：同一 ref 下三个镜像、定时与手动全部进一条队列串行执行，避免并发改同一批 `latest` / `<minor>` 标签。group 带 `github.ref`，不同分支/标签各自成队、互不等待——从非默认分支手动触发时不会排在默认分支的定时任务后面。

但镜像名来自 `GITHUB_REPOSITORY`、不含 ref：不同分支产出的仍是同一批标签，跨 ref 并发有覆盖风险，试推请显式传 `IMAGE` 指到自己的路径。

关键的是 `queue: max`。concurrency 默认是 `queue: single`——同组**只保留 1 个 pending**，新触发会把更早排队的 run 取消掉（Actions 页面上看就是「旧的被取消」），这与 `cancel-in-progress` 的值无关。`max` 允许最多 100 个 run 按 FIFO 依次等待，只有队列满时溢出的新 run 才会被取消。

`cancel-in-progress: false` 必须保留，不要改成 `true`——把正在推 manifest 的那次构建砍掉，会留下半套标签；而且 `queue: max` 与 `cancel-in-progress: true` 组合会直接触发 workflow 校验错误。

### 定时任务只认 UTC

GitHub 的 `cron` 只按 UTC 解析，不会跟随仓库时区。本仓库直接写 UTC 时间：`5 0 * * *` / `5 1 * * *` / `5 2 * * *`，即 UTC 00:05 / 01:05 / 02:05（= 北京时间 08:05 / 09:05 / 10:05）。不要为了「和 CNB 同时刻」把北京 00:05 换算成 `5 16 * * *`——那会跑到 UTC 下午。

三个时间各差 1 小时是给基座留的缓冲：浏览器镜像的基座就是 00:05 UTC 那次 `build-alpine` 产出的 `latest`，间隔太小会在基座还没推完 manifest 时就去解析、直接报「找不到基座」，或者拿到上一批的旧 digest。**只改一个时间时务必保持基座早于两个浏览器镜像**。

另外还有三个 GitHub 侧限制：

- 定时 workflow 只会在**默认分支**上生效，且只跑该分支最新一次提交里的定义；
- fork 仓库里的定时任务默认不启用，需要在 fork 的 Actions 页手动启用（或用 `workflow_dispatch` 手动跑）；
- 仓库连续 60 天没有提交（issue、PR 也算活动）时，GitHub 会自动停用定时任务，需要手动 `Run workflow` 或提交一次才会恢复。

### 标签同步 workflow：sync-labels.yml

`.github/workflows/sync-labels.yml` 不参与构建，只维护 Issue 标签。它从 [.github/dependabot.yml](../.github/dependabot.yml) 的 `updates[].labels` 里抽出所有标签名去重，为每个标签自动 `gh label create --force`（已存在则更新颜色 / 描述）：

- **触发**：`push` 到任意分支且改动了 `.github/dependabot.yml`，或 `workflow_dispatch` 手动跑。这样往 dependabot 配置里新增一个 `labels` 条目后，仓库里的 Issue 标签会自动跟上，不用手工去建。
- **颜色**：对标签名取 `md5` 前 6 位做颜色；若前两位是 `ff` / `fe` / `fd`（太浅看不清）则把首字符换成 `0` 压暗。
- **描述**：固定为 `Auto-synced from dependabot.yml`。
- **权限**：顶层 `contents: read` + `issues: write`（`gh label create` 需要写 Issue 标签）；用 Actions 内置 `secrets.GITHUB_TOKEN`，不额外配 PAT。

它与 dependabot 的依赖升级是两件事：dependabot 负责提 PR 升级 action / 基础镜像，这个 workflow 只负责让 dependabot 引用的标签在仓库里真实存在。

## 变量契约

脚本不读任何 `CNB_*`，也不需要 workflow 把镜像名拼好传进来：默认值从 Actions 内置变量派生，显式传同名变量即可覆盖（fork、本地复跑、试推）。必须由 workflow 显式传的是 `REGISTRY_TOKEN`（`GITHUB_TOKEN` 不会自动进环境变量）与 `STAGE` / `ARCH`（两阶段构建）。

| 变量                      | 默认来源 / workflow 传值                                                       | 作用                                                                         |
|---------------------------|--------------------------------------------------------------------------------|------------------------------------------------------------------------------|
| `REGISTRY_TOKEN`          | workflow：`${{ secrets.GITHUB_TOKEN }}`                                        | `docker login` 密码；Actions 临时签发，仓库里不存凭证                        |
| `STAGE`                   | workflow：`build`（两个架构 job）/ `merge`（合并 job）                         | 阶段开关；build 只建单架构，merge 合并清单、冒烟、提升标签                   |
| `ARCH`                    | workflow：`${{ matrix.arch }}`（仅 build 阶段）                                | `amd64` / `arm64`，决定构建平台与 `-linux-<arch>` 标签                       |
| `IMAGE`                   | `ghcr.io` + `GITHUB_REPOSITORY`（小写），浏览器镜像加 `/chromium` / `/firefox` | 目标镜像全名；可覆盖                                                         |
| `REGISTRY_USER`           | `GITHUB_ACTOR`                                                                 | `docker login` 用户名；可覆盖                                                |
| `REVISION`                | `GITHUB_SHA`                                                                   | 写进 OCI `revision` 标签；可覆盖                                             |
| `IMAGE_SOURCE`            | `https://github.com/<GITHUB_REPOSITORY>`                                       | 写进 OCI `source` / `url`，GHCR 靠它挂回仓库；可覆盖                         |
| `version`                 | workflow：`${{ inputs.version }}`                                              | 基座版本；浏览器镜像用它定位 GHCR 上的同名基座标签，定时/留空时跟随 `latest` |
| `expected_chromium_major` | workflow：`${{ inputs.expected_chromium_major }}`                              | Chromium 主版本断言（仅 chromium）                                           |
| `expected_firefox_major`  | workflow：`${{ inputs.expected_firefox_major }}`                               | Firefox 主版本断言（仅 firefox）                                             |

Dockerfile 里的 `ARG IMAGE_SOURCE=…`、`ARG CHROMIUM_BASE_IMAGE=alpine:${ALPINE_VERSION}`、`ARG FIREFOX_BASE_IMAGE=alpine:${ALPINE_VERSION}` 同理只是**本地手动构建的兜底默认值**：CI 的浏览器构建会把它换成 `ghcr.io/<owner>/<repo>:<version>@sha256:…`，并额外传 `*_BASE_NAME` / `*_BASE_DIGEST` 供 OCI 基座标签使用。这些 `*_BASE_*` 不经过 workflow 输入，全部由对应脚本解析后注入；要手动模拟 CI，直接给 `docker buildx build` 传同名 `--build-arg` 即可。

脚本产物：`GITHUB_OUTPUT` 里写 `image_version` / `image_digest`（chromium 是 `chromium_*` 前缀，firefox 是 `firefox_*` 前缀，另含浏览器版本），并把完整元数据写进 `.github/annotation.json` / `annotation-chromium.json` / `annotation-firefox.json`（`.gitignore` 已排除），由 workflow 的 Step Summary 与 `upload-artifact` 消费。

## 与 CNB 的实现差异

| 维度     | CNB                                                                     | GitHub Actions                                                            |
|----------|-------------------------------------------------------------------------|---------------------------------------------------------------------------|
| 地址来源 | `CNB_DOCKER_REGISTRY` + `CNB_REPO_SLUG_LOWERCASE`                       | `ghcr.io` + `GITHUB_REPOSITORY`（小写）                                   |
| builder  | `services: docker` 自带 buildx，每条 pipeline 只构建本机架构            | `docker/setup-buildx-action` 现装（docker-container driver）              |
| 构建方式 | 两条原生 pipeline（amd64 / arm64）各建一个架构，merge pipeline 合并清单 | 两个原生 Runner 各建一个架构，merge job 合并清单                          |
| arm64    | `cnb:arch:arm64:v8` 原生构建，不再模拟                                  | `ubuntu-26.04-arm` 原生构建，不再模拟                                     |
| 层缓存   | `<镜像>:buildcache-<arch>`，按 APK 索引指纹失效                         | `<镜像>:buildcache-<arch>`，按 APK 索引指纹失效                           |
| 元数据   | `.cnb/annotation*.json` → commit annotation → 徽章                      | `.github/annotation*.json` → Step Summary + `upload-artifact`（留 30 天） |
| 磁盘     | 专用 runner                                                             | hosted runner 约 14 GiB，构建 job 先跑 `prepare.sh` 删预装 SDK 腾空间     |
| 权限     | 组织密钥仓库 `imports`                                                  | `permissions: contents: read` + `packages: write` + `GITHUB_TOKEN`        |

关于 registry 缓存：两侧都按架构拆成 `<镜像>:buildcache-amd64` / `<镜像>:buildcache-arm64`（`mode=min`），避免并行构建写同一个标签互相覆盖。装包层的缓存键里带 `APK_INDEX_DIGEST`，索引不变就命中、任何包升级就重跑 `apk add`。GHCR 上会因此多两个 `buildcache-*` 标签，它们是缓存清单，不是可拉取的镜像。

关于 Alpine 为什么现在可以用缓存：单层 `RUN` 的缓存键已经带上 APK 索引指纹，命中只发生在「仓库里一个包都没变」时；一旦有包升级，索引变化会让装包层重跑，每日重建的「刷新依赖」语义不受影响。机制见[缓存实现](cache-implementation.md)。

## 权限与可见性

- 三个 workflow 顶层声明 `permissions: contents: read` + `packages: write`：前者给 `actions/checkout`，后者给脚本 `docker login` 后对 GHCR 的读写（推 manifest / `buildcache-<arch>` / 提升标签；`imagetools inspect`、冒烟 `docker pull`，浏览器镜像还要读 `build-alpine` 产出的基座）。显式声明后未列出的 scope 一律 `none`，且 `write` 隐含 `read`——**降成 `packages: read` 会让 `--push` 报 `denied: permission_denied`**。
- 包第一次被推送后，可见性由包自己的设置决定，**不会**自动跟随仓库可见性。需要匿名可拉时，去包页面（`https://github.com/users/<owner>/packages/container/alpine`；chromium 的包名是 `alpine/chromium`，URL 里写作 `alpine%2Fchromium`）把 visibility 改成 public。
- `source` 标签指回仓库后，包会挂在仓库的 Packages 区，仓库权限也才能顺延到包上。
- 构建 workflow 只有 `schedule` 与 `workflow_dispatch` 两个触发；`push` / `pull_request` 不会自动构建，也没有 PR 校验作业，改完 Dockerfile 需手动触发或本地构建验证。
- 组织仓库如果限制「Actions 创建包」（组织级 Packages 策略），首次推送会被拒；需要管理员放开，或改用有 `write:packages` 的个人访问令牌。

## 手动运行与排错

```bash
# 手动触发（等价于 CNB 的按钮）
gh workflow run build-alpine.yml -f version=3.25.1
# 浏览器镜像的 version 必须对应一个已经存在的 GHCR 基座标签：
# 先跑完上一条并等它推完，再跑这两条；否则脚本报「找不到基座」并退出
gh workflow run build-chromium.yml -f version=3.25.1 -f expected_chromium_major=155
gh workflow run build-firefox.yml  -f version=3.25.1

# 看运行状态与下载元数据
gh run list --workflow=build-alpine.yml
gh run watch
gh run download <run-id> -n alpine-annotation
```

| 症状                          | 常见原因                                                                     | 先看哪里                                              |
|-------------------------------|------------------------------------------------------------------------------|-------------------------------------------------------|
| `denied: permission_denied`   | 缺少 `packages: write`，或包已被别的仓库占用                                 | workflow 的 `permissions`、包设置                     |
| arm64 job `exec format error` | arm64 跑到了 amd64 Runner 上，或 `ARCH` 与 matrix 不一致                     | build job 的 `matrix.runner` 与 `ARCH`                |
| `找不到 <版本>-linux-<arch>`  | 对应架构的 build job 失败或还没推完（merge 只 `needs: build` 都成功才跑）    | 两个 build job 的日志                                 |
| `no space left on device`     | 浏览器镜像的层缓存与构建上下文吃满 14 GiB                                    | 「准备 Runner」步骤与 `df -h`                         |
| 定时任务不跑                  | cron 不是 UTC、不是默认分支、或仓库 60 天无提交被停用                        | workflow 的 `on.schedule`                             |
| `latest` 没前进               | 冒烟失败（时区、源行数、命令缺失、OCI 标签），脚本在提升前 `exit 1`          | merge job 日志的「冒烟测试失败」                      |
| `找不到基座 ghcr.io/…`        | 浏览器构建早于基座、`version` 指向未构建的标签，或此时基座 manifest 还没推完 | 先跑 `build-alpine.yml`，确认 GHCR 上有该标签，再重试 |
| 浏览器构建在断言处失败        | 填了 `expected_*_major`，但上游升了对应浏览器的主版本                        | 用新的主版本号覆盖，或传 `any` 跳过断言               |
| `toomanyrequests`             | Docker Hub 对匿名拉取限流（runner 是共享出口 IP）                            | 构建日志；换镜像源或配置 Docker Hub 凭证              |
| GHCR 上出现 `buildcache-*`    | 预期行为：registry 缓存清单，不是镜像标签                                    | 无需处理；不想用可传 `CACHE=off`                      |

## 维护约定

- **两份副本要同步**：改镜像内容（`.github/docker/`）或标签/冒烟/元数据（`.github/scripts/`）时，必须同时改 `.cnb/` 里的对应实现。PR 里少改一侧，等于让两个 registry 推不同内容的同名标签。
- **平台胶水各自维护**：触发器、时区、缓存后端、元数据落地、action 版本只改自己那一份，不要为了「统一」把 GitHub 侧的逻辑塞进 CNB 的 imports 体系，反之亦然。
- workflow 里用到的 action（`actions/checkout`、`docker/setup-*` 等）版本由 [dependabot](../.github/dependabot.yml) 的 `github-actions` 生态扫描，升级后至少手动跑一次三条 workflow。
- 根目录 `action.yml` 与 `scripts/action/` 是对外的 composite action，不是构建副本：改输入或步骤时同步 [github-action.md](github-action.md) 与根 [README.md](../README.md)，不需要动 `.cnb/`；根 `action.yml` 不是 workflow，`actionlint` 不校验它。
- Dockerfile 里的基础镜像标签由 dependabot 的 `docker` 生态扫描，按 `.github/docker`、`.cnb/docker` 两个目录各配一条，改动 Dockerfile 目录时记得同步 dependabot 条目。
- 不要在 GitHub workflow 里改用 `docker/build-push-action` 的三行式构建：单平台标签校验、冒烟、提升顺序都在 `.github/scripts/` 里，换成 action 等于把同一份契约再实现一遍。

## 相关文档

- [GitHub Action：alpine-run](github-action.md)
- [CNB 流水线（平台层）](cnb.md)
- [标签契约（共享）](common/tags.md)
- [CI 与定时任务（共享）](common/ci-and-schedules.md)
- [Alpine 镜像与标签](alpine/images-and-tags.md)
- [Chromium 镜像与标签](chromium/images-and-tags.md)
- [Firefox 镜像与标签](firefox/images-and-tags.md)
- [Alpine CI 流水线（CNB）](alpine/ci-pipeline.md)
- [Chromium CI 流水线（CNB）](chromium/ci-pipeline.md)
- [Firefox CI 流水线（CNB）](firefox/ci-pipeline.md)
- [贡献指南](../CONTRIBUTING.md)
