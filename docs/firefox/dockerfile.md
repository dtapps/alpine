# Dockerfile 解析

> 发布用的 Dockerfile 只有一个：在本仓库的 Alpine 基础镜像上产出中性镜像（CNB 侧先换源，再装包 → 环境变量 → 预置用户 → OCI 标签）。`Dockerfile.headless` 是 Chromium 的本地派生配方，Firefox 没有对应变体，CI 也不发布任何派生镜像。GitHub 侧不换源，没有换源层，其余步骤相同。

## 结构总览

```text
ARG ALPINE_VERSION=latest        → 构建参数：Alpine 版本（不是 Firefox 版本），默认跟随上游
ARG FIREFOX_BASE_IMAGE=alpine:${ALPINE_VERSION} → 基座引用：CI 传本仓库 Alpine 基础镜像的 digest
FROM ${FIREFOX_BASE_IMAGE}      → 本仓库 Alpine 基础镜像（默认回落官方 alpine）
RUN  换源（仅 CNB）                → 第 1 层：把 /etc/apk/repositories 的主机名换成腾讯云
RUN  装包 + 时区 + 字体缓存 + 版本断言 + 同层清理 → 第 2 层（GitHub 为第 1 层）：体积全在这里
                                   首条命令 echo APK_INDEX_DIGEST，作为装包层的缓存击穿点
ENV  TZ / LANG / LC_ALL           → 环境变量：不占层体积
ENV  FIREFOX_BIN                  → 环境变量：给下游工具链用
RUN  adduser firefox + /work      → 第 3 层：预置非 root 用户与挂载点
WORKDIR /work
LABEL …                           → OCI 元数据：不占层体积
```

镜像会到「数百 MB」量级，这是 Firefox 的依赖闭包带来的：Alpine 3.25 上 `apk add firefox` 实测 **51 个直接依赖、安装后 265.4 MiB**（包本身下载 98.2 MiB）。具体数字看 commit 元数据里的 `firefox_image_size`（见 [构建元数据](metadata-and-badges.md)）。

## ARG：Alpine 版本与基座引用

```dockerfile
ARG ALPINE_VERSION=latest
ARG FIREFOX_BASE_IMAGE=alpine:${ALPINE_VERSION}
FROM ${FIREFOX_BASE_IMAGE}

# FROM 之前声明的 ARG 在构建阶段不可见，必须重新声明才能用于 LABEL
ARG ALPINE_VERSION
ARG FIREFOX_BASE_NAME=alpine:${ALPINE_VERSION}
ARG FIREFOX_BASE_DIGEST=unknown
```

- `ALPINE_VERSION` 声明在 `FROM` **之前**才能被引用；默认 `latest`，跟随上游最新稳定版。本地构建时它决定官方基座 `alpine:<版本>`；CI 里由脚本传解析出的实际版本（如 `3.25.1`），用来写 OCI 标签，选基座标签则由 `version` 入参负责。
- `FIREFOX_BASE_IMAGE` 是实际 `FROM` 的引用。CI 传入本仓库 Alpine 基础镜像的 digest 形式（`<仓库 slug>:<version>@sha256:<digest>`），解析不到就失败；默认值 `alpine:${ALPINE_VERSION}` 只用于本地独立构建，让 Dockerfile 不依赖私有制品库也能构建。
- `FROM` 之后必须重新声明 `ALPINE_VERSION`，否则构建阶段的 `LABEL org.opencontainers.image.version` 拿到空值；`FIREFOX_BASE_NAME` / `FIREFOX_BASE_DIGEST` 只用于 OCI 的 `base.name` / `base.digest`。
- 这个参数是 **Alpine 版本**，不是 Firefox 版本。Firefox 装哪个由该分支的软件包仓库决定。

CNB 基座（本仓库 Alpine 基础镜像）已经把源的主机名换成腾讯云，`main` + `community` 两行都在；Firefox 的 STEP 1 再做一次同样的 `sed`，基座已换过时是幂等的，直接用官方 `alpine` 本地构建时则把主机名换过来。GitHub 基座从官方 `alpine` 继承的源本来就是 `main` + `community`，所以 GitHub 侧没有 STEP 1，后续步骤的编号整体比 CNB 侧少一位。

关键机制：`firefox` 在 **community** 仓库，而 Alpine 的 community 只维护到「下一个 stable 发布」。所以每个分支的 Firefox 会**冻住**：

| 分支     | 仓库里的 firefox | 构建时间   | installed size | 说明                        |
|----------|------------------|------------|----------------|-----------------------------|
| 3.20     | `132.0.2-r0`     | 2024-11-20 | 217.8 MiB      | 已 EOL，浏览器 CVE 无从修起 |
| 3.21     | `136.0.4-r0`     | 2025-03-28 | 240.8 MiB      |                             |
| 3.22     | `142.0-r0`       | 2025-08-26 | 233.9 MiB      |                             |
| 3.23     | `151.0.3-r0`     | 2026-06-02 | 253.8 MiB      |                             |
| 3.24     | `160.0-r0`       | 2026-11-16 | 277.0 MiB      |                             |
| **3.25** | **`161.0.1-r0`** | 2026-12-03 | 265.4 MiB      | 当前默认（`latest` 跟随）   |

这就是为什么不能长期停在老分支：`alpine:3.21` 里的浏览器是 2025 年 3 月的版本，浏览器 CVE 只能等换分支才修得掉。

`apk` 装的 firefox **无法钉版本**——同一分支只保留最新一个 `-rN`，钉死 `firefox=161.0.1-r0` 会在 `-r1` 发布当天构建失败。所以：

- 钉 **Alpine 分支/补丁版本**；
- 可选地用 `EXPECTED_FIREFOX_MAJOR` 断言主版本（默认空 = 不校验），填了值时漂移会让构建失败；
- 把实际版本写进 `/usr/share/alpine-firefox/VERSION` 与 CI 元数据的 `firefox_version`。

需要位级复现时，把基座引用换成 digest 形式（CI 每次构建都是这么做的）：

```bash
--build-arg FIREFOX_BASE_IMAGE=docker.cnb.cool/dtapp/alpine:3.25.1@sha256:<digest> \
--build-arg FIREFOX_BASE_NAME=docker.cnb.cool/dtapp/alpine:3.25.1 \
--build-arg FIREFOX_BASE_DIGEST=sha256:<digest>
```

本地覆盖版本（默认基座是官方 alpine）：

```bash
docker build -f .cnb/docker/Dockerfile.firefox --build-arg ALPINE_VERSION=3.25.1 -t alpine-firefox:local .
```

要以本仓库基座构建，额外传上面三个 `FIREFOX_BASE_*` 参数；取 digest 与完整示例见 [构建](build.md)。

构建老分支时要一起改断言，否则会被拦下：

```bash
docker build -f .cnb/docker/Dockerfile.firefox \
  --build-arg ALPINE_VERSION=3.23 --build-arg EXPECTED_FIREFOX_MAJOR=151 \
  -t alpine-firefox:local .
```

## STEP 1：换源（仅 CNB）

```dockerfile
RUN sed -i 's@dl-cdn.alpinelinux.org@mirrors.cloud.tencent.com@g' /etc/apk/repositories
```

| 写法                  | 为什么                                                                                            |
|-----------------------|---------------------------------------------------------------------------------------------------|
| `sed` 只换主机名      | 保留基座自带的 `main` + `community` 两行；`firefox` 在 community，两行都不能少                    |
| 不写源列表            | 版本路径与仓库结构由上游维护，本仓库不用抄一份、也不用跟着上游改                                  |
| 主机名不匹配时跳过    | `sed` 不生效，文件保持官方源，构建仍能完成——国内构建变慢，但不会因为换源失败而中断                |
| 不再单独 `apk update` | `apk add --no-cache` 自己会拉索引；源不可达会在装包层立刻报错，多一个 update 层只是多一次索引下载 |

GitHub 侧没有这一段：官方源在境外最快，基座默认的 `repositories` 已经包含 `main` + `community`，`apk add firefox` 直接可用。

## STEP 2：包清单与版本断言

```dockerfile
RUN echo "apk-index: ${APK_INDEX_DIGEST}" \
    && apk add --no-cache firefox ca-certificates font-freefont fontconfig tzdata tini \
    && if [ "$WITH_CJK" = "1" ]; then apk add --no-cache font-noto-cjk; fi \
    && if [ "$WITH_GECKODRIVER" = "1" ]; then apk add --no-cache geckodriver; fi \
    …
```

（文件里为了 diff 可读是一个包一行；`if` 用来挂 `WITH_CJK` / `WITH_GECKODRIVER` 这两个本地/下游开关，CI 不传它们。）

`echo "apk-index: ${APK_INDEX_DIGEST}"` 是缓存键的一部分：CI 在基座容器里 `apk update` 后对 `APKINDEX` 求 `sha256` 传进来，索引不变则整层命中，任何包升级则重跑 `apk add`。它取代了旧的 `CACHE_BUST` 按天击穿，机制见[缓存实现](../cache-implementation.md)。

只显式要 6 个包，其余图形/渲染依赖由 `firefox` 的 `so:` 依赖自动带入：

| 包                | 作用                                                     | 在 firefox 闭包里？              |
|-------------------|----------------------------------------------------------|----------------------------------|
| `firefox`         | 无头浏览器本体                                           | —                                |
| `ca-certificates` | 根证书，HTTPS 必需                                       | 否                               |
| `font-freefont`   | 拉丁/符号字体                                            | 否                               |
| `fontconfig`      | 字体发现与匹配，`fc-list`/`fc-match`/`fc-cache` 都在这里 | 是（显式保留以表达「必需能力」） |
| `tzdata`          | 时区数据                                                 | 否                               |
| `tini`            | PID 1 收尸 + 信号转发，约 23 KiB                         | 否                               |

自动带入、不再逐行声明的主要有：`glib`、`pango`、`gdk-pixbuf`、`gtk+3.0`、`nss`、`nspr`、`freetype`、`harfbuzz`、`libstdc++`、`fontconfig`、`ffmpeg-libavcodec`、`mesa-egl` / `mesa-gl`、`dbus-libs`、`alsa-lib`、`cairo`、`pixman`、`icu-libs` 等。**它们不是被删掉的依赖**，而是 `apk` 本来就会装：显式写出来不增体积，删掉也不减体积。

另外，`ca-certificates` 与 `tzdata` 基座已经装过；这里仍显式列出，保证用默认官方基座独立构建时也成立，重复安装是幂等的。`coreutils`、`curl`、`drill`、`git`、`gzip`、`jq`、`netcat-openbsd`、`openssl`、`perl-utils`、`tar`、`unzip`、`wget`、`zip` 不在本层安装，是从基座继承的。

> `fontconfig` 在上面两个清单里各出现一次，不是笔误：它确实在闭包内，显式写出来是为了把「字体发现与匹配是必需能力」标进依赖声明，而不是默认它能一直被间接带入。

### 体积在哪里，为什么「清理」不是体积手段

Alpine 3.25 上 firefox 包本身下载 98.2 MiB、安装后 265.4 MiB；整个依赖闭包（51 个直接依赖及其传递依赖）都落在同一个 `apk add` 层里。可剥离内容基本为零：

- 语言包是独立的 `firefox-intl`（默认不装）；
- 调试符号是独立的 `firefox-dbg`（默认不装）；
- 图形栈（mesa / gtk / nss / ffmpeg）都是运行必需，删掉浏览器起不来。

所以本层末尾的 `rm -rf` 只是兜底，真正的体积控制在「装什么」，不在「清什么」。

### 中文字体

`font-freefont` **不含任何 CJK 字形**：实测其 `.otf` 的 `cmap` 里汉字/假名/谚文码位全部为 0。所以主镜像渲染中文**一定是豆腐块**，不是「覆盖有限」。

要中文就自己构建（`--build-arg WITH_CJK=1`，装 `font-noto-cjk`，Alpine 3.25 上 installed size 88.8 MiB）；CI 不发布带字体的标签。只做简体截图的下游可以自己换更省的 `font-wqy-zenhei`（本仓库未内置）。

```bash
docker run --rm alpine-firefox:local-cjk sh -c 'fc-list :lang=zh | head -3'
```

### 版本断言与同层清理

```dockerfile
    && mkdir -p /usr/share/alpine-firefox \
    && firefox --version >/usr/share/alpine-firefox/VERSION \
    && cat /usr/share/alpine-firefox/VERSION \
    && if [ -n "$EXPECTED_FIREFOX_MAJOR" ] && [ "$EXPECTED_FIREFOX_MAJOR" != "any" ]; then
         case "$(awk '{print $3}' /usr/share/alpine-firefox/VERSION)" in
           "${EXPECTED_FIREFOX_MAJOR}".*) ;;
           *) echo "❌ 主版本漂移"; exit 1 ;;
         esac
       fi \
    && rm -rf /var/cache/apk/* /tmp/* /var/tmp/* /root/.cache /root/.mozilla
```

- 构建期跑一次 `firefox --version`：输出形如 `Mozilla Firefox 161.0.1`，第 3 列是版本号；既写出可查的版本文件，也顺便证明二进制能起来（`--version` 在创建窗口/沙箱初始化之前就退出）。
- 主版本对不上就失败，避免「镜像内容悄悄换了但没人发现」。定时任务某天变红通常就是上游换大版本了。
- 清理必须和安装**同一个 `RUN`**：跨层 `rm` 只是 whiteout，前一层的数据照样随镜像分发。

## STEP 3：时区与本地化

```dockerfile
ENV TZ=Asia/Shanghai \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8
```

`tzdata` + `ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime` + `/etc/timezone` 解决系统调用，但 Node / Python / glib 系程序读的是 `TZ` 环境变量——不给就会出现「`date` 是 CST、日志是 UTC」。

`LANG=C.UTF-8` 是 musl 的默认值，写出来是为了让上层应用看得见；`en_US.UTF-8` 在 musl 下拿不到 glibc 语义（排序、数字格式、翻译），不要为此装 glibc。页面语言由网页自身的 `lang` / `Accept-Language` 决定，需要强制时在运行时配置 profile 或 `intl.accept_languages`。

## STEP 4：下游工具链环境变量

```dockerfile
ENV FIREFOX_BIN=/usr/bin/firefox
```

- `/usr/bin/firefox` 是 Alpine `firefox` 包提供的真实入口，不是包装脚本；Selenium / geckodriver / Playwright 等下游读取 `FIREFOX_BIN` 即可。
- Firefox 没有 Chromium 的 `CHROME_BIN` / `CHROME_PATH` / `PUPPETEER_EXECUTABLE_PATH` 约定，不要照搬。需要 geckodriver 时用 `WITH_GECKODRIVER=1` 构建，或在派生镜像里 `apk add geckodriver`。

## STEP 5：预置用户与目录

```dockerfile
RUN addgroup -g 10001 firefox \
    && adduser -D -u 10001 -G firefox -h /home/firefox -s /sbin/nologin firefox \
    && mkdir -p /home/firefox /work \
    && chown firefox:firefox /home/firefox /work

WORKDIR /work
```

**默认 `USER` 仍然是 root**——容器内 root 跑无头浏览器是常见组合（尤其是在 CI 里），Firefox 本身也没有 Chromium 那种「root 必须 `--no-sandbox`」的硬性启动要求。这里只是把下游写一行 `USER firefox` 需要的东西先备好。

`WORKDIR /work` 让输出/下载有统一落点：`docker run -v "$PWD/out:/work" -w /work` 不用每次指定工作目录。注意挂载会覆盖属主，非 root 用户写宿主机目录会 permission denied。

`/tmp` 在 Alpine 里已是 1777；`--read-only` 容器要自己 `--tmpfs /tmp:rw,size=1g`。

## STEP 6：OCI 元数据

```dockerfile
LABEL org.opencontainers.image.title="alpine-firefox" \
      org.opencontainers.image.source="https://cnb.cool/dtapp/alpine" \
      org.opencontainers.image.version="${ALPINE_VERSION}" \
      org.opencontainers.image.revision="${BUILD_REVISION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.base.name="${FIREFOX_BASE_NAME}" \
      org.opencontainers.image.base.digest="${FIREFOX_BASE_DIGEST}" \
      dev.alpine-firefox.cjk="${WITH_CJK}" \
      dev.alpine-firefox.geckodriver="${WITH_GECKODRIVER}"
```

`base.name` 在本地默认构建时是 `alpine:${ALPINE_VERSION}`，CI 里换成实际的基座引用（`<仓库 slug>:<version>`）；`base.digest` 是当次基座 index 的 digest，把「用的是哪一份基座」钉住。`created` / `revision` 由 CI 传 `--build-arg`，本地直接 `docker build` 时是 `unknown`。Firefox 的精确版本放不进 `LABEL`（构建期拿不到），所以落在 `/usr/share/alpine-firefox/VERSION`，并由 CI 写进 commit 元数据。

## 可选派生：本地/下游的开关

CI 只发布一个中性镜像，`Dockerfile` 里仍保留几个开关供本地或下游派生：

| 目标        | 开关                 | 差异               | 代价      |
|-------------|----------------------|--------------------|-----------|
| 带中文字体  | `WITH_CJK=1`         | 多 `font-noto-cjk` | +88.8 MiB |
| 配 Selenium | `WITH_GECKODRIVER=1` | 多装 `geckodriver` | +2.9 MiB  |

这些开关都不进 CI 的发布契约：多装一个包用构建参数就够，不需要单独发标签。`Dockerfile.headless` 是 Chromium 的本地派生配方，Firefox 没有对应文件；需要内置默认参数的 Firefox 镜像，自己写一份很短的 Dockerfile `FROM` 已发布的 firefox 镜像，`ENV MOZ_HEADLESS=1` + `ENTRYPOINT ["/sbin/tini","--"]` 即可。

## 无头启动参数为什么不写进主镜像

是否加 `--headless`、用哪个 profile、要不要禁用内容沙箱，取决于跑容器的人。[CONTRIBUTING](../../CONTRIBUTING.md) 因此禁止把它们写进主镜像的 `ENTRYPOINT` 或包装脚本。

运行时按需追加即可：

```bash
docker run --rm --init --shm-size=1g \
  -v "$PWD/out:/work" -w /work alpine-firefox:local \
  firefox --headless --no-remote --profile /tmp/ff --window-size=1440,900 \
    --screenshot /work/page.png https://example.com
```

几个参数的事实：

- `--headless` 开启无头模式，也可用环境变量 `-e MOZ_HEADLESS=1`。
- 截图用 `--screenshot <路径>`，导出 PDF 用 `--print-to-pdf <路径>`；Firefox 没有 `--dump-dom`、`--virtual-time-budget`、`--hide-scrollbars` 这些 Chromium 开关。
- `--no-remote` 阻止连接已有实例；`--profile <目录>` 指定独立 profile，避免并发实例抢锁。
- root 环境下若渲染进程因沙箱初始化失败而崩溃，可临时用 `-e MOZ_DISABLE_CONTENT_SANDBOX=1` 排查；这是排障开关，不建议长期内置。

## root 用户这一取舍

镜像不把 `USER` 切换成非 root。Firefox 在容器内以 root 运行通常可用，但沙箱能力取决于内核与容器配置；先把用户固定成 root，等于把「谁来负责沙箱」留给使用方，而不是在镜像里做半吊子决定。

代价是明确的：任何以它为基座的生产镜像默认 root，所以 `SECURITY.md` 把它写成「已知取舍」而不是漏洞。正确做法是下游自己补：

```dockerfile
FROM docker.cnb.cool/dtapp/alpine/firefox:latest
USER firefox          # 镜像已预置 uid/gid 10001、家目录 /home/firefox、WORKDIR /work
```

换成非 root 后，内容沙箱更可能正常工作；若仍报沙箱错误，再按需用 `MOZ_DISABLE_CONTENT_SANDBOX=1` 排查。

## 新增包的标准

来自 [CONTRIBUTING](../../CONTRIBUTING.md) 的硬性规则：新增包要在 PR 里说明「解决什么场景」「增加多少体积」，能 `--no-cache` 的不留缓存。

先量体积再谈必要性：

```bash
docker build -f .cnb/docker/Dockerfile.firefox -t alpine-firefox:local .
docker run --rm alpine-firefox:local apk info -s firefox
docker image ls alpine-firefox:local
```

- 加「运行时才需要」的包（geckodriver、CJK 字体）优先做成 `WITH_*` 开关，别默认装。
- 需要编译的依赖不许进主镜像：用 `apk add --virtual .build-deps … && apk del .build-deps`（必须同一个 `RUN`）或多阶段构建。本镜像当前没有任何编译步骤，所以看不到 `--virtual`。
- `apk info -s <pkg>` 给出安装后占用，是「值不值」的直接依据。

## 改完怎么验证

```bash
docker build -f .cnb/docker/Dockerfile.firefox -t alpine-firefox:local .
docker run --rm alpine-firefox:local sh -c \
  'cat /etc/apk/repositories; firefox --version; date +%Z; echo $FIREFOX_BIN'
docker run --rm alpine-firefox:local sh -c \
  'cat /etc/timezone; readlink -f /etc/localtime; ls -l /usr/bin/firefox'
docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.base.name"}}' alpine-firefox:local
docker run --rm --shm-size=1g alpine-firefox:local sh -c \
  'mkdir -p /tmp/ff && printf "<h1>ok</h1>" >/tmp/ff.html \
   && firefox --headless --no-remote --profile /tmp/ff --screenshot /tmp/ff.png file:///tmp/ff.html \
   && test -s /tmp/ff.png'
```

基座标签那条命令：本地默认构建应输出 `alpine:latest`（或你传入的 `ALPINE_VERSION`），从 CI 产物里看应是 `<仓库 slug>:<alpine 版本>`。最后一条是渲染冒烟：不联网、不写宿主机，只要能生成非空 PNG，就说明浏览器本体与图形依赖都还在。动了字体就再验一次 `fc-list :lang=zh`（自建 `WITH_CJK=1` 镜像）。

Dockerfile 由 `dockerfmt` 格式化，改完跑 `make format-docker`；CI 不校验格式，但 diff 里的格式噪音会拖慢评审（见 [格式化](formatting.md)）。

## 相关文档

- [文档索引](README.md)
- [APK 源与网络](mirrors.md)
- [快速上手](getting-started.md)
- [构建](build.md)
