# 快速上手

> 从制品库拉到本地、在容器里把无头浏览器跑通（版本、截图、冒烟）、再把它当成其它镜像的 `FROM` 基座——三步走完，再决定深读哪一篇。

## 镜像里有什么

| 项目     | 值                                                                                                                                      |
|----------|-----------------------------------------------------------------------------------------------------------------------------------------|
| 镜像地址 | `docker.cnb.cool/dtapp/alpine/firefox`                                                                                                  |
| 基础     | 本仓库构建的 Alpine 基础镜像 `docker.cnb.cool/dtapp/alpine:<version>`（CI 按 digest 钉住；本地默认官方 `alpine:latest`）                |
| 平台     | linux/amd64、linux/arm64（多架构 manifest list + 单平台标签并存）                                                                       |
| 标签     | 与 Alpine 基座同一套：`<alpine 版本>`、`<major.minor>`、`latest`、`<版本>-linux-{amd64,arm64}`，见[镜像与标签](images-and-tags.md)      |
| 浏览器   | `firefox`，真实入口在 `/usr/bin/firefox`；3.25 上是 `161.0.1-r0`，精确版本读 `/usr/share/alpine-firefox/VERSION`                        |
| 依赖     | 显式只装 6 个包（`firefox`、`ca-certificates`、`font-freefont`、`fontconfig`、`tzdata`、`tini`），GTK/Pango/NSS 等由 `so:` 依赖自动带入 |
| 字体     | `font-freefont` + `fontconfig`，**不含任何 CJK 字形**；要中文用 `--build-arg WITH_CJK=1` 自行构建，见下文「中文页面 / 截图出现方块」    |
| 证书     | `ca-certificates`，HTTPS 页面可正常访问                                                                                                 |
| 时区     | `Asia/Shanghai`（`/etc/localtime`、`/etc/timezone` 均已写入，`TZ` 也已导出）                                                            |
| 用户     | 默认 root；已预置 `firefox`（UID/GID 10001），下游写一行 `USER firefox` 即可切换                                                        |
| 工作目录 | `/work`，属主 `firefox`                                                                                                                 |
| 体积     | `apk add firefox` 在 3.25 上是 51 个直接依赖、安装后 265.4 MiB（包下载 98.2 MiB），具体见 commit 元数据                                 |

镜像内容由 `.cnb/docker/Dockerfile.firefox` 决定，逐段解析见 [Dockerfile 解析](dockerfile.md)。

三点先说清楚，避免后面踩坑：

- **排障工具跟随基座**：基座装了 `curl`、`drill`（`dig` 的轻量替代）、`git`、`netcat-openbsd`（`nc`）、`tar` / `gzip` / `zip` / `unzip`，另有 `sha256sum` / `shasum` / `openssl` 校验摘要，Firefox 镜像继承下来；仍然没有 `bind-tools`（真正的 `dig`/`nslookup`）、`vim`、`python`、任何应用代码。它是「能跑无头 Firefox 的基座」，不是排障工具箱；抓包、复杂探测请在宿主机侧做，或基于本镜像派生一层再加。
- **体积比纯 alpine 大一个数量级属于预期**：Firefox 本体加 GTK 图形栈就是这个量级，不是构建出错。
- **镜像不内置启动参数**：是否加 `--headless`、用哪个 profile、要不要禁用内容沙箱，都由你在运行时决定。需要「不带参数就按固定方式跑」时，自己写一份很短的 Dockerfile `FROM` 本镜像，把默认参数写进 `ENV` 并用 `tini` 当 PID 1。理由见 [Dockerfile 解析](dockerfile.md)。

## 拉取镜像

```bash
# 跟随上游，随每周一、三、五 02:05（Asia/Shanghai）的定时构建更新
docker pull docker.cnb.cool/dtapp/alpine/firefox:latest

# 某个 Alpine 分支（滚动 minor）
docker pull docker.cnb.cool/dtapp/alpine/firefox:3.25

# 某次具体版本的产物（同名标签每次构建被覆盖，要固定请按 digest）
docker pull docker.cnb.cool/dtapp/alpine/firefox:3.25.1

# 工具链只吃「一标签一平台」时用单平台标签
docker pull docker.cnb.cool/dtapp/alpine/firefox:3.25.1-linux-amd64
```

`latest` 与 `<major.minor>` 是移动标签，今天拉到的和上周拉到的 digest 不同。需要固定产物时见下文「按 digest 固定拉取」。

标签里的版本是 **Alpine 版本**，不是 Firefox 版本：`3.25` 会拿到基座 `3.25` 上由该版本仓库决定的 Firefox，改不了 Firefox 主版本。脚本从基座容器读 `/etc/alpine-release` 得到实际版本（如 `3.25.1`），所以标签永远是 `3.25.1` 这种确定值，而不是入参原样。当前 `3.25` 是默认跟随的分支，仓库里是 Firefox 161；`3.20` 已 EOL，仓库里冻在 Firefox 132，别拿它当默认。完整契约在 [镜像与标签](images-and-tags.md)。

## 快速开始：一条命令跑通截图

```bash
mkdir -p out
docker run --rm --init --shm-size=1g \
  -v "$PWD/out:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --window-size=1440,900 \
    --screenshot /work/page.png https://example.com
```

`out/page.png` 出现在宿主机当前目录下。参数逐条解释：

| 参数                           | 为什么                                                                                                                   |
|--------------------------------|--------------------------------------------------------------------------------------------------------------------------|
| `--init`                       | 基础镜像没有 `ENTRYPOINT`，`firefox` 会直接当 PID 1；`--init` 塞一个收尸进程，长期跑的容器不会攒僵尸                     |
| `--shm-size=1g`                | 默认 `/dev/shm` 只有 64MB，渲染重一点的页面容易崩；Firefox 没有 Chromium 的 `--disable-dev-shm-usage` 开关，给内存最直接 |
| `--headless`                   | 无头模式；也可用 `-e MOZ_HEADLESS=1` 替代                                                                                |
| `--no-remote`                  | 不连接已有 Firefox 实例，容器里每次都是新进程                                                                            |
| `--profile /tmp/ff`            | 独立 profile 目录，避免并发或重复运行时抢锁                                                                              |
| `-v "$PWD/out:/work" -w /work` | `--screenshot` / `--print-to-pdf` 的路径是容器内路径，挂到 `/work` 才拿得到产物；`/work` 是镜像内置的工作目录            |
| `--window-size=1440,900`       | 视口尺寸；不指定时用 Firefox 默认窗口大小                                                                                |

几条参数事实，省得你反复试：

- Firefox 没有 `--no-sandbox`、`--disable-dev-shm-usage`、`--dump-dom`、`--virtual-time-budget`、`--hide-scrollbars`，这些是 Chromium 的开关，照搬会报未知参数。
- `--screenshot <路径>` 是截图，`--print-to-pdf <路径>` 是导出 PDF；两者都会在页面 `load` 后触发，没有 Chromium 那种「虚拟时间预算」。
- 并发跑多个实例时一定给不同的 `--profile` 目录，否则会撞 profile 锁。
- root 下若渲染进程因内容沙箱初始化失败而崩溃，可临时 `-e MOZ_DISABLE_CONTENT_SANDBOX=1` 排查；这是排障开关，不建议长期内置。

## 中文页面 / 截图出现方块

方块不是配置问题，是缺字形：**主镜像里没有任何 CJK 字形**。`font-freefont` 的 `.otf` 里，汉字 / 假名 / 谚文的 cmap 码位都是 0。所以中文页面渲染出来必然是豆腐块，不存在「覆盖有限、常见汉字还行」这回事。

解法是自己构建一个带字体的镜像：传 `--build-arg WITH_CJK=1`（装 `font-noto-cjk`，Alpine 3.25 上 installed size 88.8 MiB，简繁日韩全覆盖）。

```bash
# 构建带中文字形的镜像
docker build -f .cnb/docker/Dockerfile.firefox \
  --build-arg WITH_CJK=1 -t my-firefox:cjk .

# 用它截图
docker run --rm --init --shm-size=1g -v "$PWD/out:/work" -w /work \
  my-firefox:cjk \
  firefox --headless --no-remote --profile /tmp/ff \
    --screenshot /work/page.png https://example.com
```

验证字体在不在，一条 `fc-list` 就够：

```bash
# 自建的 CJK 镜像：应列出若干 Noto CJK 字体
docker run --rm my-firefox:cjk fc-list :lang=zh | head

# 默认镜像：输出为空，这就是方块的原因
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest fc-list :lang=zh | head
```

想数一下到底有多少条：`fc-list :lang=zh | wc -l`。

两个容易走偏的替代方案：

- `font-noto`（约 9 MiB）**不含 CJK**，别拿它当中文方案。
- `font-wqy-zenhei`（约 16 MiB，仅简体）比 `font-noto-cjk` 省很多，但本仓库**没有对应开关**，需要你在派生镜像里自己 `apk add`。

字体缓存构建期已经 `fc-cache -f` 过；如果你又挂了自定义字体目录进去，进容器补一次 `fc-cache -fv`。

## 容器内自检（验证清单）

起一个容器，把该验的东西一次跑完：

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:latest sh -c '
  cat /etc/alpine-release
  firefox --version
  cat /usr/share/alpine-firefox/VERSION
  echo $FIREFOX_BIN
  date +%Z
  cat /etc/timezone
  fc-list :lang=zh | wc -l
'
```

每一项对应镜像里的一段设计：

| 命令                                    | 期望结果                        | 验证什么                              |
|-----------------------------------------|---------------------------------|---------------------------------------|
| `cat /etc/alpine-release`               | 形如 `3.25.1`                   | 基础版本与 `version` 入参一致         |
| `firefox --version`                     | `Mozilla Firefox 161.0.1`       | 浏览器本体可执行                      |
| `cat /usr/share/alpine-firefox/VERSION` | 与上一条相同的版本号            | 不用启动浏览器也能查版本              |
| `echo $FIREFOX_BIN`                     | `/usr/bin/firefox`              | 下游工具链（Selenium 等）找得到浏览器 |
| `date +%Z`                              | `CST`                           | `tzdata` 与时区链接生效               |
| `cat /etc/timezone`                     | `Asia/Shanghai`                 | 按名字读时区的程序能读到              |
| `fc-list :lang=zh`                      | 默认镜像无输出，自建 CJK 有输出 | 中文字形是否具备（条数可接 `wc -l`）  |

光有版本号还不算「能跑」，再补一条渲染冒烟测试——用本地页面生成 PNG，不联网也能验证图形栈：

```bash
docker run --rm --shm-size=1g docker.cnb.cool/dtapp/alpine/firefox:latest sh -c '
  mkdir -p /tmp/ff
  printf "<h1>ok</h1>" >/tmp/ff.html
  firefox --headless --no-remote --profile /tmp/ff \
    --screenshot /tmp/ff.png file:///tmp/ff.html
  test -s /tmp/ff.png
'
```

如果 `date +%Z` 显示的是 UTC 而不是 CST，说明容器跑的不是本镜像，或者本地 `-v /etc/localtime:...` 之类的挂载覆盖了镜像内的设置。

## 截图与导出 PDF

挂一个当前目录进去，产物直接落在宿主机：

```bash
mkdir -p out

# 截图
docker run --rm --init --shm-size=1g \
  -v "$PWD/out:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --window-size=1440,900 \
    --screenshot /work/page.png https://example.com

# 导出 PDF
docker run --rm --init --shm-size=1g \
  -v "$PWD/out:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff \
    --print-to-pdf /work/page.pdf https://example.com
```

- `--screenshot` / `--print-to-pdf` 的路径必须是容器内路径，所以与 `-w /work` 配套写。
- 中文显示成方块：默认镜像没有 CJK 字形，不是加参数能解决的；用 `WITH_CJK=1` 自行构建，见上文「中文页面 / 截图出现方块」。
- 非 root 运行时注意：`-v "$PWD/out:/work"` 会覆盖镜像里 `/work` 的属主，`USER firefox` 下写不进去，要提前 `chown` 或用 `--user` 传对 UID。

## 作为其它镜像的 FROM 基座

```dockerfile
FROM docker.cnb.cool/dtapp/alpine/firefox:latest

COPY app /usr/local/bin/app
USER firefox
CMD ["/usr/local/bin/app"]
```

- 已经带了浏览器与渲染依赖（`firefox`、GTK/Pango/NSS、字体、`ca-certificates`），下游不必再装一遍；缺的只是你的业务运行时。`FIREFOX_BIN=/usr/bin/firefox` 已设，Selenium / geckodriver 等下游可直接读；需要 geckodriver 时用 `--build-arg WITH_GECKODRIVER=1` 构建，或在派生镜像里 `apk add geckodriver`。Firefox 没有 Chromium 的 `CHROME_BIN` / `PUPPETEER_EXECUTABLE_PATH` 变量，别照搬。
- 想要默认参数与 tini，自己写一份很短的 Dockerfile `FROM` 本镜像；要中文就构建一个 `WITH_CJK=1` 的版本。
- 下游自己 `docker buildx build --platform linux/amd64,linux/arm64` 时，buildx 会按目标平台从多架构 manifest list 里挑对应的层，不需要改 `FROM`。
- 默认用户是 root；生产镜像应当在自己的层里补 `USER firefox`，理由见 [Dockerfile 解析](dockerfile.md) 与 [安全基线](security-baseline.md)。
- 制品库若是私有的，先 `docker login docker.cnb.cool` 再拉取。

## 按 digest 固定拉取

标签会移动，digest 不会。要「锁定某次构建的产物」，用 digest 而不是 tag。

取当前 `latest` 的 digest：

```bash
docker buildx imagetools inspect docker.cnb.cool/dtapp/alpine/firefox:latest --format '{{.Manifest.Digest}}'
```

完整值也可以从 commit 元数据里的 `firefox_image_digest` 读（见 [构建元数据](metadata-and-badges.md)），那是构建当时写下的值。

用 digest 拉取与引用：

```bash
docker pull docker.cnb.cool/dtapp/alpine/firefox@sha256:0000000000000000000000000000000000000000000000000000000000000000
```

```dockerfile
FROM docker.cnb.cool/dtapp/alpine/firefox@sha256:0000000000000000000000000000000000000000000000000000000000000000
```

三点注意：

- `imagetools inspect` 对 `latest` 给出的是多架构 index 的 digest，按它拉取时 docker 会挑当前平台对应的清单，这是正确用法。
- CI 发布的只是一个中性镜像；自行派生的 CJK 镜像不在这套标签里，digest 也不同，引用时别混用。
- `<版本>-linux-<arch>` 这类单平台标签就是**该架构原生构建出来的镜像清单**（不用 QEMU，也不是从多架构 index 复制），不带 attestation。拿它统计体积可以直接对层求和，但**跨架构时仍然要用 `latest` 这类多架构标签**——单平台标签里只有那一个架构。

## 下一步读哪篇

| 你的目的                       | 先读                             |
|--------------------------------|----------------------------------|
| 搞清楚镜像每一层是怎么来的     | [Dockerfile 解析](dockerfile.md) |
| 换 APK 源、排查装包慢          | [APK 源与网络](mirrors.md)       |
| 自己构建，或改构建脚本         | [构建](build.md)                 |
| 标签命名与选择                 | [镜像与标签](images-and-tags.md) |
| 浏览器起不来、截图是白屏或方块 | [排错手册](troubleshooting.md)   |

## 相关文档

- [文档索引](README.md)
- [Dockerfile 解析](dockerfile.md)
- [镜像与标签](images-and-tags.md)
- [README](../../README.md)
