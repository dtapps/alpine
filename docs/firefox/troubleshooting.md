# 排错手册

> 按症状查：先在总表里定位到主题与对应文档，再跳到本册对应小节复制命令；每条都给出原因、可执行处置和延伸阅读。本页出现频率最高的不是流水线，而是无头 Firefox 的启动参数、沙箱与 `/dev/shm`。

## 症状总表

| 症状                                                             | 可能原因                                                                | 处置                                                                             | 对应文档                               |
|------------------------------------------------------------------|-------------------------------------------------------------------------|----------------------------------------------------------------------------------|----------------------------------------|
| `FROM` 阶段拉不到基础镜像                                        | 基座引用无效：CI 里基座标签不存在，本地则是 alpine tag 不存在或网络不通 | 先跑 build-alpine 产出基座，或本地换真实存在的 alpine tag                        | [构建](build.md)                       |
| `apk add` 超时或 404                                             | 镜像站未同步新 minor、源站故障、基座源主机不是你预期的那个              | CNB 检查 `sed` 目标主机，GitHub 检查官方源连通性                                 | [APK 源与网络](mirrors.md)             |
| buildx 报 bootstrap 失败                                         | 自建了 `docker-container` builder                                       | 删掉自建 builder，用 CNB 内置 builder                                            | [构建](build.md)                       |
| push 返回 401 / 403                                              | token 缺失或过期 / 无该仓库写权限                                       | 核对 `imports` 与 registry 地址                                                  | [CI 流水线](ci-pipeline.md)            |
| 元数据里 digest 是 `unknown`                                     | 取不到 manifest digest，或元数据步骤没跑                                | 手动 `imagetools inspect` 复核                                                   | [构建元数据](metadata-and-badges.md)   |
| 构建日志出现「APK 索引解析失败」                                 | 一次性容器里 `apk update` 失败（网络或源不可达）                        | 本次自动降级为 `CACHE=off`，修好网络后重跑即可                                   | [缓存实现](../cache-implementation.md) |
| 带缓存的构建在推送后失败                                         | registry 不接受 buildx 缓存清单                                         | 脚本会自动去掉缓存重试；反复出现就传 `CACHE=off`                                 | [缓存实现](../cache-implementation.md) |
| 徽章灰色或显示 `unknown`                                         | key 拼错、annotation 未写入、看错 commit                                | 对照元数据 key 与写入步骤                                                        | [构建元数据](metadata-and-badges.md)   |
| 体积显示 `unknown`                                               | 取到的对象里没有 `layers` 字段（拿到的是 index）                        | 按平台清单 digest 再取 `--raw`                                                   | [构建元数据](metadata-and-badges.md)   |
| 单平台标签里看到的东西与预期不符                                 | 分不清 index 与镜像清单                                                 | `--raw` 里有 `layers` 才是镜像清单                                               | [镜像与标签](images-and-tags.md)       |
| 渲染进程崩溃 / 内容进程初始化失败                                | root 运行、宿主禁止 userns，内容沙箱起不来                              | 加 `-e MOZ_DISABLE_CONTENT_SANDBOX=1` 排障；长期方案是 `USER firefox` 或调整宿主 | [安全基线](security-baseline.md)       |
| 渲染进程崩溃 / 日志里出现 `/dev/shm` 相关报错                    | 容器默认 `/dev/shm` 只有 64MB，渲染写满                                 | `--shm-size=1g`，或 `--tmpfs /dev/shm:rw,size=1g`                                | [快速上手](getting-started.md)         |
| 并发实例互相踢：`SingletonLock` / `profile appears to be in use` | 多个实例共用同一个 profile 目录                                         | 每个实例显式传 `--profile /tmp/<name>`                                           | 本册「并发实例互相踢」                 |
| 截图或 PDF 是空白                                                | 页面没加载完、窗口太小、输出路径不可写                                  | 设 `--window-size`、检查 URL 与退出码                                            | [快速上手](getting-started.md)         |
| 中文显示成方块、页面缺字                                         | 主镜像的 `font-freefont` 完全不含 CJK 字形（实测 cmap 里码位为 0）      | 用 `WITH_CJK=1` 自建（`font-noto-cjk`，+88.8 MiB），`fc-list :lang=zh` 验证      | [Dockerfile 解析](dockerfile.md)       |
| 挂了自定义字体但页面仍缺字                                       | 挂载后没重建 fontconfig 缓存                                            | `fc-cache -fv` 后重新 `fc-list`                                                  | [Dockerfile 解析](dockerfile.md)       |
| `firefox: not found`                                             | 用了纯 alpine 基础镜像，或派生镜像删了包                                | 换成 `docker.cnb.cool/dtapp/alpine/firefox`，核对二进制                          | [快速上手](getting-started.md)         |
| 渲染 / 截图一直不返回                                            | 页面资源挂住、容器出不了网，或 profile 被远程实例占用                   | 先用本地 `about:blank` 区分，再用 `--no-remote` 和独立 profile                   | [快速上手](getting-started.md)         |
| 容器内时间是 UTC                                                 | 时区未生效，`/etc/localtime` 被覆盖或删了 tzdata                        | 检查时区文件与 `TZ` 变量                                                         | [Dockerfile 解析](dockerfile.md)       |
| 容器里找不到 `curl` / `nc` / `drill` / `git`                     | 用错了镜像，或派生镜像裁掉了基座里的工具（本镜像默认继承它们）          | 对照 `FROM`；需要 `dig` 时在派生镜像加 `bind-tools`                              | [安全基线](security-baseline.md)       |
| `make format` 报 command not found                               | 本机缺某个格式化工具                                                    | 按工具链文档安装，或用 `FORMAT_STRICT=1` 确认缺失项                              | [格式化](formatting.md)                |
| 页面没有构建按钮 / 点了不触发                                    | 按钮 `event` 与 workflow 触发键不一致或未 include                       | 三处事件名对齐                                                                   | [CI 流水线](ci-pipeline.md)            |
| PR 被 SCA 拦住                                                   | `failOnSeverity: high` 命中 high 及以上漏洞                             | 升级包或确认误报，不要关掉门禁                                                   | [安全基线](security-baseline.md)       |

## 构建阶段

### 找不到基座

脚本在 `FROM` 之前先解析基座 digest，失败时的报错是 `❌ 找不到基座 <仓库 slug>:<version>：先运行 build-alpine 流水线并传入相同的 version…`。它发生在构建阶段之前，说明本仓库基座仓库里没有对应标签：

- 定时任务：当天 `00:05` 的基座构建失败或还没跑完，`<仓库 slug>:latest` 不存在；
- 手动填了具体版本（`3.25` / `3.25.1`）：基座侧从未以该版本构建过，或者被清理了；
- 在 fork / 私有仓库里只跑了 Firefox 流水线，基座路径解析到你的命名空间，那里还没有产物。

```bash
# 直接确认标签与 digest
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine:latest
```

处置：先用「打包 Alpine 镜像」按钮以相同 `version` 跑一次基座流水线，成功后再重跑 Firefox。Firefox 脚本不会退回官方 `alpine`，所以这一步不能跳过。

### `FROM` 拉取失败

CI 里 `FROM` 用 `FIREFOX_BASE_IMAGE` 指向本仓库基座 `<仓库 slug>:<version>@sha256:…`，本地不传它时才落到官方 `alpine`。所以先分清场景：

```bash
# 1) CI：基座标签是否存在（不存在会先报「找不到基座」，见上一小节）
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine:3.25
# 2) 本地：官方 alpine tag 是否存在、网络是否通
docker buildx imagetools inspect alpine:3.25
# 3) 用 latest 对照：latest 也失败说明是网络/registry 不可达，而不是版本号写错
docker buildx imagetools inspect alpine:latest
```

处置：CI 里先以相同 `version` 跑一次 build-alpine，让基座标签就位；本地要么换真实存在的 alpine tag，要么显式传 `FIREFOX_BASE_IMAGE` 指向已拉到的基座。`version` 填 `3.25`、`3.25.1` 这类 Alpine 版本号，不要写成 `v3.25`。也别忘了 `version` 是 **Alpine 版本**，填 Firefox 版本号（例如 `161`）会被 `build-firefox.sh` 直接拦下（它的校验只放行 `latest` 与 `3.25` / `3.25.1` 这类版本号）。

想构建非默认分支（例如 `3.21`）时，本地 `FROM` 能过（基座是官方 `alpine:3.21`），但紧接着会被 Dockerfile 的版本断言拦下——这仍是**预期行为**：得同时传 `--build-arg EXPECTED_FIREFOX_MAJOR=<该分支的 firefox 主版本>`（3.21 是 136，3.22 是 142），并且清楚那个分支的 firefox 已经冻结、3.20 更是早已 EOL。CI 里还要求基座仓库已有 `3.21` 标签，否则会先停在「找不到基座」。

定时任务传的是 `version=latest`，脚本先用它选基座 `<仓库 slug>:latest`，读容器得到实际版本（如 `3.25.1`）后再传 `--build-arg ALPINE_VERSION=3.25.1`。本地不传 `FIREFOX_BASE_IMAGE` 时基座是官方 `alpine:latest`，与 CI 的私有基座不是同一份。所以「定时任务失败、本地构建成功」时，先看 Runner 出网与基座标签，再看你本地是否钉了与 CI 不同的 `ALPINE_VERSION` / `FIREFOX_BASE_IMAGE`。

### `apk add` 超时或 404

镜像里没有单独的 `apk update` 层，`apk add --no-cache` 自己拉索引。源路径不在本仓库手写：基座自带的 `/etc/apk/repositories` 已经是 `vX.Y` 的 `main` + `community` 两行，CNB 的 STEP 1 只用 `sed` 把主机名换成腾讯云；GitHub 侧不覆写，沿用官方源的两行。

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest \
  sh -c 'cat /etc/alpine-release; cat /etc/apk/repositories'
```

看到报错 URL 里的主机不是预期的那一个，说明换源没生效或被人为改过：CNB 侧检查 `sed` 是否命中 `dl-cdn.alpinelinux.org`，GitHub 侧检查是否有人加了换源步骤。只剩 404 而主机正确，是源站尚未同步该 minor：CNB 侧只有腾讯云一台源，没有跨站兜底，只能等同步或按变更流程临时补源；GitHub 侧是官方源。不要为了绕开 404 临时堆一堆镜像站——不同同步进度的仓库之间容易撞上依赖版本冲突。

Firefox 镜像还有一类特有表现：索引拉取通过但 `apk add` 阶段报某个依赖 `unavailable`。那是包名或仓库归属在 Alpine 新版本里变了（`firefox` 与它的图形栈属于这一类），不是网络问题，处置见 [维护手册](maintenance.md) 的「大版本升级」第三步。

### buildx bootstrap 失败

不要自建 builder。CNB 的 `services: docker` 默认已内置 buildx（每条 pipeline 只构建本机架构，不需要 QEMU）：

```bash
docker buildx version
docker buildx ls
docker buildx inspect
```

`build-firefox.sh` 在开始构建之前就跑 `version` 与 `inspect` 自检。若在受限容器里执行过 `docker buildx create --driver docker-container`，会因拉不起嵌套 buildkitd 而 bootstrap 失败：删掉该 builder，回到内置的实例，同时确认 workflow 里声明了 `services: docker`。

## 推送与制品库

### push 401 / 403

401 是认证失败，403 是认证通过但没有目标仓库的写权限。

```bash
# 变量是否注入（imports 引入的环境变量）
printf '%s\n' "${CNB_DOCKER_REGISTRY}" "${CNB_TOKEN_USER_NAME}"
# 手动复现登录（本地复现请换自己 fork 的地址）
docker login -u "${CNB_TOKEN_USER_NAME}" -p "${CNB_TOKEN}" "${CNB_DOCKER_REGISTRY}"
```

凭证来自 `imports` 里引入的组织密钥仓库，仓库内没有任何字面量。缺变量通常是 `imports` 那一行被删或路径写错；能登录但 403 则是账号对该仓库没有推送权限。不要拿线上路径 `docker.cnb.cool/dtapp/alpine/firefox` 做实验性推送——Firefox 镜像每次推送都是数百 MB，实验性推送还会把 `latest` 一起挪走。

### manifest list 与单平台标签的区别

| 标签                                       | 承诺的平台范围 | `--raw` 里看到的对象                  |
|--------------------------------------------|----------------|---------------------------------------|
| `latest`、`<major.minor>`、`<alpine 版本>` | amd64 + arm64  | 含两个平台条目的 manifest list        |
| `<版本>-linux-amd64`、`<版本>-linux-arm64` | 单一平台       | 直接指向该架构的镜像清单，含 `layers` |

单平台标签是该架构 build pipeline 直接推送的产物（构建时关掉了 attestation；GitHub 侧的 merge 会再用 `imagetools create` 把它指到同一份 digest），**不再是**带 attestation 的 index：

```bash
# 有 layers 就说明拿到的是镜像清单
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine/firefox:3.25.1-linux-amd64 --raw | head -5
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine/firefox:latest --raw | head -5
```

第二行输出的是 index（只有平台条目，没有 `layers`），这是多架构标签的正常形态。看到 index 就以为「多架构合并失败」是常见误判；真正要小心的是拿 index 去求体积，会得到几 KB 的假值（见下文「体积显示 `unknown`」）。如果你在单平台标签里看到 index，说明那是旧产物或有人手工重推过这个 tag。

### digest 缺失

构建成功但元数据里 `firefox_image_digest` 是 `unknown`：脚本用 `imagetools inspect --format '{{.Manifest.Digest}}'` 取 index digest，取不到才写 `unknown`。

```bash
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine/firefox:latest --format '{{.Manifest.Digest}}'
```

无输出的常见原因是推送步骤并未真正完成（前面的 `buildx build --push` 非零退出但后续步骤仍在跑），或者该 tag 在制品库里尚未可读。Firefox 镜像层大，推送耗时长，网络抖动下更容易出现「推了一半」；先确认构建阶段的退出码，再重复上面的命令。

## 元数据与徽章

### 徽章灰色或 `unknown`

三个原因按概率排：

1. annotation 步骤没执行。构建在某一步 `exit 1`，写入元数据的 `cnbcool/annotations` 阶段根本没跑。
2. key 拼写不一致。可写入的 key 只有 `firefox_image_ref`、`firefox_image_version`、`firefox_image_digest`、`firefox_image_digest_short`、`firefox_image_size`、`firefox_image_size_arm64`、`firefox_base_image`、`firefox_base_digest`、`firefox_apk_index_digest`、`firefox_apk_versions`、`firefox_cache`、`firefox_version`、`firefox_built_at`、`revision`。
3. 看的是另一条 commit。徽章里的 `latest` 指默认分支最近一次构建，不是「最近一次手动构建」。

```bash
# 核对脚本真正写出的 key
grep -n '^[[:space:]]*"firefox_\|^[[:space:]]*"revision"' .cnb/scripts/build-firefox.sh
```

`firefox_version` 是浏览器版本：标签只固定 Alpine 版本，同一个标签里的 Firefox 会随上游补丁漂移，所以「这个 digest 里是哪个浏览器」只能看这个 key。`firefox_base_image` / `firefox_base_digest` 记录本次构建叠在哪个基座上，用来回答「这个 Firefox 镜像是从哪份 Alpine 基座出来的」。

### 体积显示 `unknown`

体积是按单平台镜像清单里的层求和，多架构 index 没有可加总的「总拉取体积」。脚本内部若取到的不是镜像清单，会返回 `-1` 并打一行警告，写成元数据时回落成 `unknown`。

先确认取到的是什么。单平台标签现在直接指向该架构的镜像清单，所以通常直接就能看到 `layers`：

```bash
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine/firefox:3.25.1-linux-amd64 --raw | head -5
```

没有 `layers` 就说明拿到的是 index（旧产物，或你误用了多架构标签），改从多架构 index 里取出该平台镜像清单的 digest，再对 digest 取原文：

```bash
PLATFORM_DIGEST=$(docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine/firefox:latest --format \
  '{{range .Manifest.Manifests}}{{if and (eq .Platform.OS "linux") (eq .Platform.Architecture "amd64")}}{{.Digest}}{{end}}{{end}}')
docker buildx imagetools inspect "docker.cnb.cool/dtapp/alpine/firefox@${PLATFORM_DIGEST}" --raw | head -5
```

输出里有 `layers` 就说明取对了；没有、或求和小于 1MB（本镜像数百 MB 量级，低于 1MB 必然取错了对象），再去检查单平台标签是否推送成功。

## 容器内：无头浏览器

这一节是本镜像最高频的问题来源。所有示例都假设容器内以 root 运行（这也是默认值），镜像取自 `docker.cnb.cool/dtapp/alpine/firefox:latest`。

### 先把启动参数放对位置

基础镜像刻意不内置任何启动参数：是否 `--headless`、用哪个 profile、是否禁用内容沙箱，取决于使用方的运行环境，写进 `ENTRYPOINT` 等于替所有下游决定启动参数（[CONTRIBUTING](../../CONTRIBUTING.md) 的硬性规则）。三种落地方式：

| 方式                                   | 适合                                               |
|----------------------------------------|----------------------------------------------------|
| 命令行直接传 `firefox --headless …`   | 一次性排查，或脚本里参数各不相同（推荐）           |
| `-e MOZ_HEADLESS=1` + 命令行任务参数   | 不想每次都写 `--headless`，又不想改镜像            |
| 自建 `FROM` 派生镜像 + `tini` 当 PID 1 | 不想每次拼命令行；`docker run <自建镜像>` 就直接跑 |

推荐写法：

```bash
docker run --rm --init --shm-size=1g \
  -v "$PWD/out:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --window-size=1440,900 \
    --screenshot /work/page.png https://example.com
```

参数本身有几条容易踩的事实：

- Firefox 没有 Chromium 的 `--no-sandbox`、`--disable-dev-shm-usage`、`--dump-dom`、`--hide-scrollbars`、`--force-color-profile`、`--virtual-time-budget`，照搬不会生效。
- `--headless` 是无头入口，`MOZ_HEADLESS=1` 是等价的环境变量形式；`--headless=new` / `--headless=old` 是 Chromium 的写法。
- `--screenshot <path>` 截静态图，`--print-to-pdf <path>` 导 PDF，`--window-size <w>,<h>` 决定视口。
- `--profile <dir>` 指定独立 profile；`--no-remote` 阻止连接到同机已有的 Firefox 实例。排查并发与 `SingletonLock` 时这两个参数最有用。
- 需要「默认无头 + 优雅收尸」时，自己写一个很短的派生镜像：

  ```dockerfile
  FROM docker.cnb.cool/dtapp/alpine/firefox:latest
  ENV MOZ_HEADLESS=1
  ENTRYPOINT ["/sbin/tini", "--", "firefox"]
  ```

### 沙箱：渲染进程起不来

Firefox 的内容进程沙箱依赖宿主提供 user namespace 等能力。容器里以 root 运行、宿主禁止 unprivileged userns、或 seccomp/AppArmor 收紧时，常见表现是渲染进程反复崩溃、截图命令非零退出，日志里出现 sandbox / content process 相关字样。这不是镜像坏了：`firefox --version` 能输出就说明二进制与依赖都在。

```bash
# 先确认浏览器可用
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest firefox --version

# 排障：关闭内容沙箱，验证是否沙箱问题
docker run --rm --shm-size=1g \
  -e MOZ_DISABLE_CONTENT_SANDBOX=1 \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --screenshot /tmp/ok.png about:blank
```

处置按场景选：

- **一次性排障**：加 `-e MOZ_DISABLE_CONTENT_SANDBOX=1`。加了就正常，说明镜像本身没问题，问题在运行环境。
- **要保留沙箱**：镜像预置了非 root 用户 `firefox`（UID/GID `10001`，家目录 `/home/firefox`），派生镜像里写一行 `USER firefox`；`/work` 的属主也是 `firefox`。宿主侧还要允许 userns，或按需给容器加权限。
- **不要因为看到崩溃就重建镜像**：先跑 `firefox --version` 与 `about:blank` 截图，区分「运行环境」与「镜像内容」。

`MOZ_DISABLE_CONTENT_SANDBOX` 始终是**使用方的运行时选择**，不在镜像里，理由见上一小节。

### `/dev/shm` 太小导致崩溃

Docker 默认给容器 `/dev/shm` 64MB，Firefox 用它做渲染进程的共享内存。页面元素多、分辨率高或并发截图时很快写满，表现为渲染进程崩溃、页面空白、退出码非 0，日志里常能看到 `shm` / `shared memory` 相关的字样。

```bash
# 1) 常规做法：放大 /dev/shm
docker run --rm --shm-size=1g \
  -v "$PWD:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff \
    --screenshot /work/page.png https://example.com

# 2) 改不了 --shm-size 时：显式挂一个更大的 tmpfs
docker run --rm --tmpfs /dev/shm:rw,size=1g \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --screenshot /tmp/ok.png about:blank

# 3) 根文件系统只读时：/tmp 与 /dev/shm 都必须显式给可写落点
docker run --rm --read-only --shm-size=1g \
  --tmpfs /tmp:rw,size=1g --tmpfs /dev/shm:rw,size=1g \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --screenshot /tmp/ok.png about:blank
```

几种手段的分工：

- `--shm-size=1g` 把 `/dev/shm` 放大，受宿主内存限制。
- `--tmpfs /dev/shm:rw,size=1g` 适合无法调 `--shm-size` 的环境，效果与调大 `/dev/shm` 等价，但不落在容器可写层。
- `--read-only` 时 `/tmp` 也变成只读，必须像上面第 3 条那样单独挂一个 tmpfs，否则 Firefox 的 profile 无处可写。

`--disable-dev-shm-usage` 是 Chromium 的参数，Firefox 不认；对应做法是把 `/dev/shm` 放大或改用 tmpfs。

### 并发实例互相踢：`SingletonLock`

多个实例共用同一个 profile 目录时，第二个实例会报 `SingletonLock` / `profile appears to be in use`，表现为启动即失败或反复重启。镜像默认的 profile 位于当前用户家目录（root 下是 `/root/.mozilla`），所以同容器并发多个实例必须各自指定目录：

```bash
# 每个实例给独立 profile，目录名带上你自己的任务标识
docker run --rm --shm-size=1g \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/shot-1 \
    --screenshot /tmp/shot-1.png https://example.com
```

同时跑多个实例时，把 `--profile` 分别指到 `/tmp/shot-2`、`/tmp/shot-3`。`--no-remote` 也要带上，否则新进程可能试图连到已有实例而不是新建。

### 截图或 PDF 是空白

先分清「浏览器不可用」与「这个页面没渲染好」：对 `about:blank` 截图能生成非空 PNG，说明浏览器与依赖都在，问题在页面或参数。

```bash
docker run --rm --shm-size=1g -v "$PWD:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff \
    --screenshot /work/blank.png about:blank
ls -l blank.png
```

`about:blank` 正常、目标页面空白时，常见原因：

| 原因                           | 表现                             | 处置                                                             |
|--------------------------------|----------------------------------|------------------------------------------------------------------|
| 页面没加载完就截               | 图片或文字只有一部分，或整页空白 | 先确认 URL 可从容器访问；需要等待时改用 Playwright/Selenium 控制 |
| 默认窗口太小，内容在可视区之外 | 只有页头，主体空白               | 加 `--window-size=1440,900`                                      |
| 输出路径不可写                 | 退出码非 0，或文件根本不存在     | 挂载卷并用绝对路径，例如 `-v "$PWD:/work" -w /work`              |
| 页面需要登录 / 滚动触发        | 首屏正常，后续内容缺失           | 命令行给不了，交给 Playwright / Selenium 的等待策略              |

Firefox 没有 `--virtual-time-budget`，不要照搬 Chromium 的「等 N 毫秒」参数；需要精细等待或滚动时，用自动化驱动而不是命令行截图。

### 中文显示成方块

主镜像渲染中文**必然是豆腐块**，不是「覆盖有限」：`font-freefont` 的 12 个 `.otf` 里，`cmap` 中的汉字 / 假名 / 谚文码位**全部为 0**（FreeSans 4622 个字形、FreeSerif 8087 个字形，其中 CJK 一个都没有）。`font-freefont` 负责的是拉丁字母与符号，不是中文。

先确认容器里到底有没有中文字体：

```bash
# 默认镜像：输出为空
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest sh -c 'fc-list :lang=zh | head'
# 自建的 CJK 镜像：应当列出若干 Noto CJK 字族
docker run --rm my-firefox:cjk sh -c 'fc-list :lang=zh | head'
```

处置按场景选：

| 场景                    | 做法                                                              | 体积代价               |
|-------------------------|-------------------------------------------------------------------|------------------------|
| 需要中文截图 / 抓中文站 | 自建：`--build-arg WITH_CJK=1` 装 `font-noto-cjk`，简繁日韩全覆盖 | +88.8 MiB（installed） |
| 只要简体、想更省一点    | 派生镜像里装更小的中文字体包（属于下游自选，本期未内置）          | 视字体包而定           |
| 已有自己的一套字体      | 挂载字体目录后必须 `fc-cache -fv` 重建缓存                        | 字体本身大小           |

```bash
# 自建带中文字形的镜像
docker build --build-arg WITH_CJK=1 -f .cnb/docker/Dockerfile.firefox -t my-firefox:cjk .

# 挂载自定义字体后重建缓存，否则 fontconfig 看不到新字族
docker run --rm -v "$PWD/fonts:/usr/share/fonts/custom:ro" \
  docker.cnb.cool/dtapp/alpine/firefox:latest sh -c \
  'fc-cache -fv && fc-list | grep -i custom | head'
```

- `fontconfig` 包自带 `fc-list`、`fc-match`、`fc-cache`，用它们判断「字体在不在」比看截图快；构建期已经跑过 `fc-cache -f`。
- 需要给基础镜像加字体，就按「场景 + 体积代价」写进 PR（[CONTRIBUTING](../../CONTRIBUTING.md) 的硬性规则），不要往主镜像里随手塞。

### `firefox: not found`

`/usr/bin/firefox` 是本镜像里固定的二进制路径（真实可执行文件，不是启动脚本）。找不到通常只有三种原因：

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest sh -c \
  'ls -l /usr/bin/firefox; firefox --version'
```

| 原因                                               | 判断                                                      |
|----------------------------------------------------|-----------------------------------------------------------|
| `FROM` 用的是纯 `alpine` 或别的基础镜像            | 检查派生镜像 `Dockerfile` 的 `FROM` 行                    |
| 派生镜像里删了包（`apk del firefox`、大范围 `rm`） | 检查派生镜像的清理步骤                                    |
| 拉到的不是本仓库产物（名字相似的另一镜像）         | 对照 commit 元数据里的 `firefox_image_digest` 确认 digest |

### 渲染 / 截图一直不返回

按「先证明浏览器可用，再证明网络可用，最后给独立 profile」的顺序排：

```bash
# 1) 浏览器自身：不进网络，秒回说明渲染栈正常
docker run --rm --shm-size=1g \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --screenshot /tmp/blank.png about:blank
# 2) 目标页面：换独立 profile，避免撞上已有实例
docker run --rm --shm-size=1g -v "$PWD:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff \
    --screenshot /work/page.png https://example.com
```

第 1 步就卡住，问题在容器（`/dev/shm`、沙箱参数）；第 1 步正常、第 2 步卡住，问题在页面或网络：

- 页面有长轮询、websocket、永不结束的第三方脚本时，`load` 事件可能永远不触发；命令行截图没有等待上限，需要改用 Playwright / Selenium 控制超时。
- 容器出不了网时，请求会挂到超时：先在容器内用继承自基座的 `curl -v` / `nc -zv` / `drill` 探活，再用宿主机侧命令复核目标可达与 DNS；真正的 `dig`（`bind-tools`）不在镜像里，见下一小节。
- HTTPS 页面报证书错误，先怀疑派生镜像裁掉了 `ca-certificates`。

## 容器内：其它

### 镜像内路径与环境变量

排查前先对齐这几个固定值，省得在容器里翻目录：

| 项                       | 值                                                                                       |
|--------------------------|------------------------------------------------------------------------------------------|
| 工作目录                 | `/work`（`WORKDIR`，属主 `firefox`；`-v $PWD:/work` 会覆盖属主，非 root 可能写不进去）   |
| 默认用户                 | root；镜像预置 `firefox`，UID/GID `10001`，家目录 `/home/firefox`，shell `/sbin/nologin` |
| 浏览器二进制             | `/usr/bin/firefox`                                                                       |
| `FIREFOX_BIN`            | `/usr/bin/firefox`（供 Playwright / Selenium 读取）                                      |
| `TZ` / `LANG` / `LC_ALL` | `Asia/Shanghai` / `C.UTF-8` / `C.UTF-8`                                                  |
| 版本文件                 | `/usr/share/alpine-firefox/VERSION`                                                      |

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest sh -c \
  'env | grep -E "FIREFOX|^TZ=|^LANG=|^LC_"; id; pwd; cat /usr/share/alpine-firefox/VERSION'
```

细节：

- Firefox 没有 Chromium 的 `CHROME_BIN` / `CHROME_PATH` / `PUPPETEER_EXECUTABLE_PATH` 约定，不要照搬；Playwright 读取 `FIREFOX_BIN`。
- 默认 `USER` 仍是 root，这是既有取舍（root + 关闭内容沙箱是无头容器的常见组合）。要非 root：派生镜像写一行 `USER firefox`，并确认 `/work` 的写权限。
- 输出目录优先用 `/work`（构建期已 `chown firefox:firefox`），别写进容器可写层。

### 时区不对

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest sh -c 'date; cat /etc/timezone; ls -l /etc/localtime'
```

期望 `date` 显示 `CST`、`/etc/timezone` 为 `Asia/Shanghai`、`/etc/localtime` 指向 `/usr/share/zoneinfo/Asia/Shanghai`。派生镜像里常见三种破坏方式：删了 `tzdata`、覆盖了 `/etc/localtime`、在 `docker run` 时传了别的 `TZ`。基础镜像本身没问题的话，先查派生镜像的清理步骤。

### `curl` / `nc` / `drill` / `git` 找不到

先确认是不是用错了镜像：这几个工具由本仓库的 Alpine 基座提供，Firefox 镜像默认继承，正常情况下 `curl --version`、`nc -h`、`drill -v`、`git --version` 都能直接跑。报 `not found` 通常是 `FROM` 用了官方 `alpine` 或别的镜像，或者派生镜像裁掉了基座里的工具。

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest sh -c \
  'command -v curl nc drill git; curl --version | head -1'
```

仍然没有、或需要 `dig` / `nslookup`（`bind-tools` 没装），按需在派生镜像里补：

```dockerfile
# 该派生镜像确实需要在容器内排查时才加，并说明场景与体积代价
FROM docker.cnb.cool/dtapp/alpine/firefox:latest
RUN apk add --no-cache bind-tools
```

也可以直接在宿主机侧排查，把容器只当成执行渲染的地方。不要把额外的排障工具加进 Firefox 层——基座已经有一套，再叠加会让每个下游都背上重复的体积与攻击面（理由见 [安全基线](security-baseline.md)）。

### 格式化工具缺失

```bash
command -v yamlfmt gojq jsonfmt sql-formatter markdownfmt shfmt dockerfmt
```

缺哪个装哪个，安装命令见 [格式化](formatting.md)。`make format` 在工具缺失时默认跳过并打印安装提示；要确认到底缺了哪些，用 `FORMAT_STRICT=1 make format`，缺失项会直接失败。

## 按钮与事件

### 按钮不存在或点了没反应

按钮定义与流水线监听是两处配置，靠事件名逐字对上：

```bash
grep -n 'event:' .cnb/web_trigger.yml
grep -rn 'web_trigger_' .cnb/workflows/ .cnb.yml
```

当前可用的事件名是 `web_trigger_build_alpine`、`web_trigger_build_chromium`、`web_trigger_build_firefox`、`web_trigger_codewiki`。三处必须联动：workflow 里的触发键、`.cnb/web_trigger.yml` 的 `event`、`.cnb.yml` 的 `include` 列表。漏掉 `include` 时按钮存在但没人监听，表现为点下去没有任何构建记录。按钮的 `version` 输入项填的是 Alpine 版本，留空按 `latest` 处理。

## PR 门禁

### PR 被 SCA 拦住

`.cnb/workflows/sca.yml` 的 `pull_request.target` 给漏洞扫描与 License 扫描都设了 `failOnSeverity: high`，high 及以上即让流水线失败。这是唯一的硬门禁，先确认拦你的是哪一类：

```bash
# 本次改动是否碰了包的声明
git diff --stat -- .cnb/docker/Dockerfile.firefox
```

处置分三种：升级到已修复版本（换 Alpine 版本或换包）；确认是上游尚未修复的 CVE，那它不该在这个 PR 里解决，按 [安全基线](security-baseline.md) 的链条等上游；确认是误报后再动扫描配置。Firefox 依赖多，这类红灯里「上游未修的 Firefox / `nss` / `freetype` CVE」占比不低，不要为了过门禁注释掉 `failOnSeverity`——push 侧的全量报告会失去对照基线。

顺带说明：构建流水线只有手动与定时两个入口，PR 不会触发镜像构建，因此没有「PR 上跑一次 amd64 构建」的兜底；改完 Dockerfile 要么本地构建一次，要么手动触发流水线验证。

### AI 评审只评论不阻断

`fail_on_critical: false` 是刻意设置：评审输出建议，阻断权在 SCA。想让它更安静就调 `exclude_categories` 或 `min_severity`，不要靠忽略评论来「通过」检查。

## 相关文档

- [CI 流水线](ci-pipeline.md)
- [构建](build.md)
- [快速上手](getting-started.md)
- [构建元数据](metadata-and-badges.md)
- [维护手册](maintenance.md)
- [安全基线](security-baseline.md)
