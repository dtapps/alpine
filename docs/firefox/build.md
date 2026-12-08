# 构建

> 本地一次 `docker build` 验内容，CI 一次 `buildx build` 出多架构——同一份 Dockerfile、同一个 `ALPINE_VERSION` 参数，差别只在基座来源与产物怎么落地：CI 以本仓库构建的 Alpine 基础镜像为基座（digest 钉住），本地默认用官方 `alpine`。CI 只发布一个中性镜像，标签与 alpine 同款 5 个。

## 本地单架构

```bash
docker build -f .cnb/docker/Dockerfile.firefox -t alpine-firefox:local .
```

不传 `--build-arg` 时用 Dockerfile 的默认值 `ALPINE_VERSION=latest`，基座随之落到官方 `alpine:latest`（本地构建不依赖私有仓库）。要复用本仓库构建的 Alpine 基础镜像，传 `FIREFOX_BASE_IMAGE`（见下文「基座来源」）。构建期已经替你做了一次 `firefox --version`：结果写进镜像内 `/usr/share/alpine-firefox/VERSION`，并（在传入 `EXPECTED_FIREFOX_MAJOR` 时）与断言值比对，对不上就构建失败。所以「构建成功」本身已经证明浏览器装上了。

再验一次它真的能跑起来渲染：

```bash
# 1. 浏览器本体与版本
docker run --rm alpine-firefox:local firefox --version
docker run --rm alpine-firefox:local cat /usr/share/alpine-firefox/VERSION

# 2. 渲染冒烟（不进网络，用本地页面生成 PNG）
docker run --rm --shm-size=1g alpine-firefox:local sh -c '
  mkdir -p /tmp/ff
  printf "<h1>ok</h1>" >/tmp/ff.html
  firefox --headless --no-remote --profile /tmp/ff \
    --screenshot /tmp/ff.png file:///tmp/ff.html
  test -s /tmp/ff.png
'
```

- 构建上下文是仓库根目录（命令最后的 `.`），Dockerfile 在 `.cnb/docker/`，所以必须 `-f` 指定。
- `ALPINE_VERSION` 是 **Alpine 版本**，不是 Firefox 版本。CI 里 `version` 入参只用来选基座标签（`latest` / `3.25` / `3.25.1` → `docker.cnb.cool/dtapp/alpine:<同名>`），随后 `ALPINE_VERSION` 被覆盖成从基座容器读出的实际版本；本地不传 `FIREFOX_BASE_IMAGE` 时则落到官方 `alpine:<ALPINE_VERSION>`。Firefox 装哪个版本由该 Alpine 分支的软件包仓库决定。
- `curl` / `nc` / `drill` / `git` / `tar` / `zip` 继承自基座，容器内可直接用；`dig`（`bind-tools`）、`vim`、`python` 仍然不装。
- `--shm-size=1g` 是容器 `/dev/shm` 只有 64MB 时的标准应对；Firefox 没有 Chromium 的 `--disable-dev-shm-usage`，也没有 `--no-sandbox`。

## 构建参数

| 参数                            | 默认                       | 作用                                                             |
|---------------------------------|----------------------------|------------------------------------------------------------------|
| `ALPINE_VERSION`                | `latest`                   | CI 传解析出的实际版本；本地决定官方基座 `alpine:<版本>`          |
| `FIREFOX_BASE_IMAGE`            | `alpine:${ALPINE_VERSION}` | 基座镜像引用；CI 传 `<基座仓库>:<version>@sha256:…` 钉死 digest  |
| `FIREFOX_BASE_NAME`             | `alpine:${ALPINE_VERSION}` | 写进 OCI 标签 `org.opencontainers.image.base.name`               |
| `FIREFOX_BASE_DIGEST`           | `unknown`                  | 写进 OCI 标签 `org.opencontainers.image.base.digest`             |
| `WITH_CJK`                      | `0`                        | `1` 时装 `font-noto-cjk`（+88.8 MiB）。CI 不传；需要中文时自己传 |
| `WITH_GECKODRIVER`              | `0`                        | `1` 时装 `geckodriver`（+2.9 MiB），Selenium 需要时才装          |
| `EXPECTED_FIREFOX_MAJOR`        | 空                         | Firefox 主版本断言，不符则构建失败；留空或传 `any` 跳过          |
| `APK_INDEX_DIGEST`              | `0`                        | 装包层的缓存击穿点；CI 传 APK 仓库索引的 sha256，索引变则重装    |
| `BUILD_DATE` / `BUILD_REVISION` | `unknown`                  | 写进 OCI 标签，由 CI 注入                                        |

### 基座来源

`FROM` 由 `FIREFOX_BASE_IMAGE` 决定，所以同一个 Dockerfile 能同时服务两种场景：

| 场景     | `FIREFOX_BASE_IMAGE`                                                       | 说明                                                        |
|----------|----------------------------------------------------------------------------|-------------------------------------------------------------|
| 本地构建 | 不传，默认 `alpine:${ALPINE_VERSION}`                                      | 只需要 Docker Hub，不需要私有仓库凭证                       |
| CI 构建  | `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:<alpine 版本>@sha256:…` | 脚本先解析实际版本，再取该版本标签的 digest，取不到直接失败 |

本地复用基座时手动钉 digest：

```bash
docker build -f .cnb/docker/Dockerfile.firefox \
  --build-arg FIREFOX_BASE_IMAGE=docker.cnb.cool/dtapp/alpine:latest@sha256:<digest> \
  --build-arg FIREFOX_BASE_NAME=docker.cnb.cool/dtapp/alpine:latest \
  --build-arg FIREFOX_BASE_DIGEST=sha256:<digest> \
  -t alpine-firefox:local .
```

基座 API 注意：`latest` 由每周一、三、五 `00:05`（Asia/Shanghai）的 build-alpine 任务刷新；填具体版本（`3.25.1`）前，基座仓库里必须已有同名标签，否则脚本在解析 digest 时就会失败，不会悄悄退回官方 `alpine`。

可选派生（CI 不发布）：

```bash
# 中性镜像（CI 发布的就是这个）
docker build -f .cnb/docker/Dockerfile.firefox -t alpine-firefox:local .

# 中文字体（默认镜像不含 CJK 字形，截中文网页一定是豆腐块）
docker build -f .cnb/docker/Dockerfile.firefox --build-arg WITH_CJK=1 \
  -t alpine-firefox:local-cjk .

# geckodriver（Selenium）
docker build -f .cnb/docker/Dockerfile.firefox --build-arg WITH_GECKODRIVER=1 \
  -t alpine-firefox:local-selenium .
```

Firefox 没有 `.cnb/docker/Dockerfile.headless` 那样的现成派生文件（那个文件是 Chromium 的）。需要默认无头参数 + `tini` 时，自己写一份很短的 Dockerfile `FROM` 已发布镜像：

```dockerfile
ARG BASE_IMAGE=docker.cnb.cool/dtapp/alpine/firefox:latest
FROM ${BASE_IMAGE}
ENV MOZ_HEADLESS=1
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["firefox", "--version"]
```

## 多架构的三种落地方式

| 方式     | 关键参数                                    | 产物                       | 限制                              |
|----------|---------------------------------------------|----------------------------|-----------------------------------|
| `--load` | `--platform linux/amd64 --load`             | 本地 image store           | 只能单平台                        |
| `--push` | `--platform linux/amd64,linux/arm64 --push` | 仓库，多架构 manifest list | 需先 `docker login`，产物不在本地 |
| OCI tar  | `--output type=oci,dest=out.tar`            | 本地 tar 文件              | 不能 `docker load`                |

- `--load` 的限制来自本地 image store 不支持 manifest list：多平台 + `--load` 会直接报 `docker exporter does not currently support exporting manifest lists`。要本地同时拿到两个架构，只能分两次单平台 `--load`，而两次会争抢同一个标签名，所以本地多平台验证通常改用 OCI tar。
- `--push` 是 CI 唯一使用的模式。本地不要随手 `--push` 到 `docker.cnb.cool/dtapp/alpine/firefox`，会覆盖对外标签。
- `--output type=oci,dest=out.tar` 把多平台产物落成一个 OCI layout 的 tar。本镜像含 Firefox，两个平台的 tar 加起来是数百 MB 量级，留档前留意磁盘。

本地多架构示例：

```bash
docker buildx create --name alpine-firefox-multi --driver docker-container --bootstrap --use
docker buildx build --platform linux/amd64,linux/arm64 \
  -f .cnb/docker/Dockerfile.firefox \
  -t alpine-firefox:local --output type=oci,dest=out.tar .
```

第一行的自建 builder 只需要执行一次：默认的 `docker` driver 不支持多平台。**但这只适用于本地**——CNB 的 `services: docker` 已内置 buildx，流水线里不要再 `docker buildx create --driver docker-container`，受限容器里拉不起嵌套 buildkitd，会以 bootstrap 失败告终；CI 侧每条 pipeline 只构建一个架构，多架构由 merge 拼清单产生。

## buildx 常用参数与缓存

| 参数                              | 作用                 | 本仓库用法                                                  |
|-----------------------------------|----------------------|-------------------------------------------------------------|
| `-f`                              | 指定 Dockerfile      | `.cnb/docker/Dockerfile.firefox`                            |
| `--platform`                      | 目标平台             | CI 每条 pipeline 只给一个 `linux/<arch>`，本地一次给两个    |
| `--build-arg`                     | 传构建参数           | `ALPINE_VERSION` / `FIREFOX_BASE_*` / `APK_INDEX_DIGEST` 等 |
| `--push`                          | 构建完直接推送       | 每个架构各推一次                                            |
| `--pull`                          | 强制刷新基础镜像     | 全部带上，否则可能用 builder 里旧标签对应的基座层           |
| `--provenance=false --sbom=false` | 关闭默认 attestation | 让清单只剩镜像本身，合并 index 时条目干净、digest 好对      |
| `--cache-from` / `--cache-to`     | 跨流水线层缓存       | 两侧都按架构拆成 `<镜像>:buildcache-<arch>`（`mode=min`）   |

缓存的两条规律，第二个是本仓库特有的坑：

- **同一个 builder 内的层缓存自动复用**，所以本地一次多平台构建不会重复干活；CI 侧则是两个架构并行、各写自己的缓存 ref。
- **跨轮次缓存必须能被击穿**。启用缓存后，如果 Dockerfile 一个字都没改，装包层会一直命中缓存——上游 firefox 出了补丁也进不来。解法不是按天传日期，而是把 APK 仓库索引做成指纹：构建前在基座容器里 `apk update`，对 `APKINDEX.*` 求 `sha256`，作为 `--build-arg APK_INDEX_DIGEST` 传进去，并在装包层 `echo` 出来。索引不变 → 整层命中；任何包升级 → 索引变 → 整层重跑。

```bash
# CI 每条 pipeline 只构建一个架构，缓存 ref 拼 -<arch>（GitHub 侧同样是按架构拆开）
docker buildx build --platform "linux/${ARCH}" \
  --cache-to "type=registry,ref=${IMAGE}:buildcache-${ARCH},mode=min" \
  --cache-from "type=registry,ref=${IMAGE}:buildcache-${ARCH}" \
  --build-arg APK_INDEX_DIGEST="${APK_INDEX_DIGEST}" \
  -f .cnb/docker/Dockerfile.firefox -t "${IMAGE}:<alpine 版本>-linux-${ARCH}" --push .
```

- 第一次构建时缓存 ref 还不存在，脚本会先 `imagetools inspect` 探测，不存在就只写不读。
- 解析索引失败时脚本自动把本次降级成 `CACHE=off`（`--no-cache` 全量重建），不会带着空键读旧缓存。
- 带缓存的构建失败时（个别 registry 不接受缓存清单），脚本去掉缓存重试一次。
- 首次构建慢是常态：`firefox` 在 3.25 上有 51 个直接依赖、安装后 265.4 MiB，下载与解包占掉大部分时间。换 `ALPINE_VERSION` 会连同基座 digest 一起变，从 `FROM` 开始全量失效，等于重新装一遍。

### 基座变更与缓存

基座引用是 `FROM` 的一部分，所以「基座换了」和「Dockerfile 改了」一样会命中不了旧缓存：

- **同一轮构建**：脚本先解析基座 digest 再传给 `FIREFOX_BASE_IMAGE`，一次构建只有一个基座，层缓存正常复用。
- **跨轮次**：基座 `latest` 每次被 build-alpine 覆盖，digest 一变，`FROM` 这层及其下游自动失效——不需要额外击穿手段，这层「基座更新 → Firefox 重建」是由 digest 自然传导的。`APK_INDEX_DIGEST` 只解决「基座没变、上游 firefox 包出了补丁」这一种情况。
- **不要把基座写成浮动 tag**：CI 里传的是 `@sha256:…` 形式，保证同一次构建里解析到的基座和标签里记录的 `base.digest` 是同一个东西。

## CI 构建脚本逐段

`.cnb/scripts/build-firefox.sh` 被 `source` 执行而不是 `sh build-firefox.sh`，因为 `##[set-output]`、登录态与 `trap cleanup` 都要留在当前 shell。

1. **version 清洗与校验**：先 `tr -d '[:space:]'`、`sed 's/[^[:print:]]//g'` 去空白与不可打印字符，空值回落 `latest`；再用 `grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?$'` 只放行 `latest` 或 `3.25` / `3.25.1` 这类 Alpine 版本号，其它直接 `exit 1`。填 Firefox 主版本号（例如 `161`）会被这一步拦下，而不是等到 `FROM <基座>:161` 报一句难懂的错。

2. **主版本断言参数**：`expected_firefox_major` 为空时不追加参数（Dockerfile 默认值也不断言）；填主版本号（如 `161`）时转成 `--build-arg EXPECTED_FIREFOX_MAJOR=<主版本>`；填 `any` 时同样传入，Dockerfile 据此跳过断言。

3. **登录与构建元数据**：凭证来自 `imports` 引入的组织环境，仓库里不存在任何 token，见 [安全基线](security-baseline.md)；`BUILD_DATE` / `BUILD_REVISION` 在这一段算出。

4. **buildx 自检**：打印 `docker buildx version` 并用 `docker buildx inspect` 确认 builder 可用。builder 不可用时立刻停下，不必等到基座解析。

5. **解析基座**：按 `version` 映射到本仓库的基座标签（`latest` → `<仓库 slug>:latest`，否则 `<仓库 slug>:<version>`），启动一个容器读 `/etc/alpine-release` 得到实际版本（如 `3.25.1`），再确认 `<仓库 slug>:3.25.1` 存在并取它的 index digest。取不到就 `die`，不会退回官方 `alpine`——这是 Firefox 构建对 build-alpine 产物的硬依赖。之后把 digest 同时传进 `FIREFOX_BASE_IMAGE`（真正给 `FROM` 用）和 `FIREFOX_BASE_DIGEST`（给 OCI 标签）。

6. **公共构建参数**：`--pull`、attestation 开关（老版本 buildx 不认 `--provenance` 时自动跳过）、`ALPINE_VERSION`、三个 `FIREFOX_BASE_*`、`APK_INDEX_DIGEST`、`BUILD_DATE`、`BUILD_REVISION`。缓存 ref 按架构读写 `<镜像>:buildcache-<arch>`；`APK_INDEX_DIGEST` 在基座 digest 解析之后算，索引解析失败会把本次降级成 `CACHE=off`。

7. **原生单架构构建（`STAGE=build`）**：每条 pipeline 只构建自己那个架构的中性镜像，恒定推 `<alpine 版本>-linux-<arch>`（脚本从基座解析出来的实际版本，不是入参）；amd64 与 arm64 各在自己的原生 Runner 上跑，不用 QEMU；成功后 `cnb:resolve` 通知 merge。

8. **合并清单（`STAGE=merge`）**：两个 `cnb:await` 等 `build-firefox-amd64` / `build-firefox-arm64` 就绪，脚本取两份单架构清单的原文，通过 registry API 拼成一个多架构清单并 `PUT` 成 `<alpine 版本>`。CNB 制品库不支持 `imagetools create` 需要的 blob 复制，所以用 API 直挂，digest 逐字节不变：

| 多架构                       | 单平台                                     |
|------------------------------|--------------------------------------------|
| `<alpine 版本>`（如 3.25.1） | `<alpine 版本>-linux-{amd64,arm64}`        |
| `<major.minor>`（如 3.25）   | 由基座同名标签对齐后提升，无独立单平台标签 |
| `latest`                     | 同上                                       |

这一步把原来「同样的内容反复构建」彻底省掉了：两个架构各原生构建一次，多架构清单只是把它们拼成一个 index，一致性是构造出来的。

merge 里还有两道门闸：冒烟测试通过后，才提升 `<major.minor>` 与 `latest`；提升前还要确认 `dtapp/alpine:<同名标签>` 已指向本次基座 digest，否则跳过——手动构建旧分支时，Firefox 的 `latest` 不会被拉回去。

9. **元数据汇总**：`docker buildx imagetools inspect` 取 index digest；体积按平台算，单架构清单 `--raw` 里就有 `layers`，求和即可（脚本保留了「退回 index 子 digest」的兜底路径）。Firefox 版本用 `docker run … firefox --version` 取，写进 `firefox_version`——标签只固定 Alpine 版本，同一个标签里的浏览器会漂，只有这个 key 能回答「这个 digest 里是哪个 Firefox」。再用一次 `docker run` 读产物容器的 `/lib/apk/db/installed`，按脚本里的关键包清单（浏览器本体、显式安装项与安全敏感的传递依赖）过滤后写成单行 `name=version` 的 `firefox_apk_versions`——依赖闭包很大，全量记录会把评论淹没。基座信息同时写进 `firefox_base_image` / `firefox_base_digest`，可以反查这次构建叠在哪个基座上。结果写成 `.cnb/annotation-firefox.json`，由流水线里的 `cnbcool/annotations` 插件写进当前 commit 元数据，README 徽章从 `/-/badge/annotation/commit/latest/{key}` 读。细节见 [构建元数据](metadata-and-badges.md)。

## 构建失败怎么定位

| 现象                                              | 常见原因                                          | 处置                                                                                           |
|---------------------------------------------------|---------------------------------------------------|------------------------------------------------------------------------------------------------|
| `❌ version 只接受…`                              | 填了 Firefox 版本号或非法字符                     | 填 `latest`、`3.25`、`3.25.1` 这类 Alpine 版本号                                               |
| `❌ 找不到基座 <仓库 slug>:<version>`             | 基座仓库里没有同名标签                            | 先跑 build-alpine 产出该标签（`latest` 由每周一、三、五 `00:05` 任务刷新），或改用已存在的版本 |
| `FROM` 阶段失败                                   | `FIREFOX_BASE_IMAGE` 指向的基座拉不到             | 本地核对 `FIREFOX_BASE_IMAGE`；CI 里检查上一条的基座解析是否通过                               |
| `❌ firefox 主版本与 EXPECTED_FIREFOX_MAJOR 不符` | 上游在该分支升了 Firefox 主版本                   | 跑一次渲染冒烟确认无回归，更新 Dockerfile 默认值；临时可传 `any`                               |
| `docker login` 返回 401                           | `CNB_TOKEN` / `CNB_TOKEN_USER_NAME` 未注入        | 检查 `imports` 是否成功、环境仓库是否可读                                                      |
| buildx 自检失败或 bootstrap 超时                  | 误建了 `docker-container` builder                 | 去掉自建 builder，直接用平台内置的                                                             |
| `apk add` 卡住或超时                              | 某个源当前不可用                                  | 按 [APK 源与网络](mirrors.md) 在宿主机探活源地址                                               |
| 构建耗时远超预期                                  | 缓存未命中，或换了 `ALPINE_VERSION`               | 首次或换基座后慢属正常；查 annotation 里的 `firefox_cache` / `firefox_apk_index_digest`        |
| 单平台标签报 `digest 取不到`                      | 该架构的 build 还没推成功，或 `--provenance` 没关 | 手工 `imagetools inspect` 复核单架构清单                                                       |
| merge 停在 `cnb:await`                            | 某个架构的 build 失败，没执行 `cnb:resolve`       | 先看失败的那条 build，`latest` 不会提升                                                        |
| 元数据 `firefox_image_digest` 为 `unknown`        | `imagetools inspect` 没取到 digest                | 先确认推送成功，再手工跑一次 `imagetools inspect`                                              |
| 渲染冒烟失败                                      | 截图命令参数写错、profile 不可写或图形依赖缺失    | 按 [排错手册](troubleshooting.md) 用本地页面单独复现                                           |

定位手法：

- 脚本每段都有 `echo` / `info` 标记，日志里最后出现的标记就是失败位置。
- 关键命令失败都会 `die`，不会出现「命令失败但流水线继续」的假成功。
- 需要复现单条命令时，把 `${CNB_*}` 换成自己的值，在本地按同样的参数跑一次。

## 改动后怎么验证

构建工作流只有手动与定时两种触发，`push` / `pull_request` 都不会自动构建。改完 Dockerfile 或构建脚本后，要验证就手动触发一次对应流水线（CNB 按钮 / `gh workflow run`），或按上面的命令本地构建；没有 PR 校验作业兜底。

## 先在 fork 或私有路径试推

- 镜像是从**运行流水线的那个仓库**的 slug 推出去的：`IMAGE` = `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}/firefox`，所以从 fork 或自己的仓库触发，产物落到 `docker.cnb.cool/<你的命名空间>/alpine/firefox`，不会碰 `dtapp/alpine`。
- 基座同样按运行仓库解析：`BASE_REPO` = `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}`。fork 里只跑 Firefox 流水线是不够的，得先在你的命名空间跑一次 build-alpine 产出 `<你的命名空间>/alpine:latest`，否则脚本会在基座解析处直接失败。本地试推则手动传 `FIREFOX_BASE_IMAGE`，或直接用它默认的官方 `alpine`。
- 本地试推自己的 tag：

```bash
docker login <your-registry>
docker buildx build --platform linux/amd64,linux/arm64 \
  -f .cnb/docker/Dockerfile.firefox \
  -t <your-registry>/alpine-firefox:test --push .
```

- 不要在 `dtapp/alpine/firefox` 上做实验性推送：`latest` 是对外标签，一次错推会直接影响所有以 `FROM ...:latest` 构建的下游。另外它和 Alpine 基础镜像共用 `dtapp/alpine` 这个仓库前缀，试推时务必带上 `/firefox` 子路径，别把标签推到 `dtapp/alpine` 上。
- 改完脚本用 `shfmt -i 2 -ci -bn -s -ln bash` 的规则对齐（`make format-shell`），再跑一遍 `shellcheck -s sh <file>`。

## 相关文档

- [文档索引](README.md)
- [Dockerfile 解析](dockerfile.md)
- [CI 流水线](ci-pipeline.md)
- [构建元数据](metadata-and-badges.md)
- [开始使用](getting-started.md)
- [排错手册](troubleshooting.md)
