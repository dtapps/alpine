# Alpine 基础镜像 + Chromium + Firefox 镜像

[![CNB 定时构建](https://cnb.cool/dtapp/alpine/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/alpine/-/pipeline) [![CNB 流水线配置](https://cnb.cool/dtapp/alpine/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/alpine/-/blob/main/.cnb.yml) [![CNB 漏洞扫描](https://cnb.cool/dtapp/alpine/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/alpine/-/security) [![CNB 访问次数](https://commit.cool/badge/visit/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 拉取次数](https://commit.cool/badge/package/docker/pulls/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 星标](https://cnb.cool/dtapp/alpine/-/badge/star)](https://cnb.cool/dtapp/alpine) [![CNB 复刻](https://cnb.cool/dtapp/alpine/-/badge/fork)](https://cnb.cool/dtapp/alpine) [![CNB 主要语言](https://commit.cool/badge/language/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 许可证](https://commit.cool/badge/license/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 存储用量](https://commit.cool/badge/usage/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB Git 存储](https://commit.cool/badge/usage/git/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB LFS 存储](https://commit.cool/badge/usage/lfs/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 仓库年龄](https://commit.cool/badge/age/dtapp/alpine)](https://cnb.cool/dtapp/alpine)

[![GitHub Alpine 构建](https://github.com/dtapps/alpine/actions/workflows/build-alpine.yml/badge.svg)](https://github.com/dtapps/alpine/actions/workflows/build-alpine.yml) [![GitHub Chromium 构建](https://github.com/dtapps/alpine/actions/workflows/build-chromium.yml/badge.svg)](https://github.com/dtapps/alpine/actions/workflows/build-chromium.yml) [![GitHub Firefox 构建](https://github.com/dtapps/alpine/actions/workflows/build-firefox.yml/badge.svg)](https://github.com/dtapps/alpine/actions/workflows/build-firefox.yml) [![GitHub 访问次数](https://visitor-badge.laobi.icu/badge?page_id=dtapps.alpine)](https://github.com/dtapps/alpine) [![GHCR Alpine 拉取次数](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fghcr-badge.elias.eu.org%2Fapi%2Fdtapps%2Falpine&query=downloadCount&label=GHCR%20Alpine%20%E6%8B%89%E5%8F%96&logo=docker&logoColor=white&color=2496ed)](https://github.com/dtapps/alpine/pkgs/container/alpine) [![GHCR Chromium 拉取次数](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fghcr-badge.elias.eu.org%2Fapi%2Fdtapps%2Falpine%25252Fchromium&query=downloadCount&label=GHCR%20Chromium%20%E6%8B%89%E5%8F%96&logo=docker&logoColor=white&color=2496ed)](https://github.com/dtapps/alpine/pkgs/container/alpine%2Fchromium) [![GHCR Firefox 拉取次数](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fghcr-badge.elias.eu.org%2Fapi%2Fdtapps%2Falpine%25252Ffirefox&query=downloadCount&label=GHCR%20Firefox%20%E6%8B%89%E5%8F%96&logo=docker&logoColor=white&color=2496ed)](https://github.com/dtapps/alpine/pkgs/container/alpine%2Ffirefox) [![GitHub 星标](https://img.shields.io/github/stars/dtapps/alpine?label=%E6%98%9F%E6%A0%87)](https://github.com/dtapps/alpine) [![GitHub 复刻](https://img.shields.io/github/forks/dtapps/alpine?label=%E5%A4%8D%E5%88%BB)](https://github.com/dtapps/alpine) [![GitHub 主要语言](https://img.shields.io/github/languages/top/dtapps/alpine)](https://github.com/dtapps/alpine) [![GitHub 许可证](https://img.shields.io/github/license/dtapps/alpine?label=%E8%AE%B8%E5%8F%AF%E8%AF%81)](https://github.com/dtapps/alpine) [![GitHub 存储](https://img.shields.io/github/repo-size/dtapps/alpine?label=%E5%AD%98%E5%82%A8)](https://github.com/dtapps/alpine) [![GitHub 创建于](https://img.shields.io/github/created-at/dtapps/alpine?label=%E5%88%9B%E5%BB%BA%E4%BA%8E)](https://github.com/dtapps/alpine) [![GitHub 提交频率](https://img.shields.io/github/commit-activity/m/dtapps/alpine?label=%E6%8F%90%E4%BA%A4%E9%A2%91%E7%8E%87)](https://github.com/dtapps/alpine) [![GitHub 最近提交](https://img.shields.io/github/last-commit/dtapps/alpine?label=%E6%9C%80%E8%BF%91%E6%8F%90%E4%BA%A4)](https://github.com/dtapps/alpine) [![GitHub 贡献者](https://img.shields.io/github/contributors/dtapps/alpine?label=%E8%B4%A1%E8%B4%A1%E8%80%85)](https://github.com/dtapps/alpine)

本仓库用两套流水线构建三个自建镜像：CNB 推送到制品库（`docker.cnb.cool/dtapp/alpine`），GitHub Actions 推送到 GHCR（`ghcr.io/dtapps/alpine`）。两个平台各维护一份 Dockerfile 与构建脚本（有意复制，不互相引用），标签契约保持一致；改镜像内容或标签规则时两份都要改，平台层说明见 [docs/cnb.md](docs/cnb.md) 与 [docs/github.md](docs/github.md)。

## 三个镜像

| 镜像                             | CNB 地址                                | GitHub 地址（GHCR）              | Dockerfile（两份副本）                                               | 文档                                      |
|----------------------------------|-----------------------------------------|----------------------------------|----------------------------------------------------------------------|-------------------------------------------|
| Alpine 基础镜像                  | `docker.cnb.cool/dtapp/alpine`          | `ghcr.io/dtapps/alpine`          | `.cnb/docker/`、`.github/docker/` 下的 `Dockerfile.alpine`           | [docs/alpine/](docs/alpine/README.md)     |
| Alpine + Chromium 无头浏览器镜像 | `docker.cnb.cool/dtapp/alpine/chromium` | `ghcr.io/dtapps/alpine/chromium` | 同目录下的 `Dockerfile.chromium`（`Dockerfile.headless` 仅本地派生） | [docs/chromium/](docs/chromium/README.md) |
| Alpine + Firefox 无头浏览器镜像  | `docker.cnb.cool/dtapp/alpine/firefox`  | `ghcr.io/dtapps/alpine/firefox`  | 同目录下的 `Dockerfile.firefox`                                      | [docs/firefox/](docs/firefox/README.md)   |

镜像地址不是写死的：CNB 侧由 `CNB_DOCKER_REGISTRY` + `CNB_REPO_SLUG_LOWERCASE` 派生，GitHub 侧由 `ghcr.io` + `GITHUB_REPOSITORY` 派生（详见对应平台文档）。

构建脚本同样是两份副本：CNB 用 `.cnb/scripts/build-*.sh`，GitHub 用 `.github/scripts/build-*.sh`。两侧的标签名、提升顺序、冒烟断言必须保持一致，平台胶水（触发器、缓存、元数据落地）各自维护。

**怎么区分这三个镜像**

- **定位不同**：Alpine 是「进容器就能 `apk add` / `curl` / `drill` / `git` / `nc` / `tar` / `zip` 的调试基座」，几十 MB；Chromium 与 Firefox 是「容器里跑无头浏览器」的运行环境，数百 MB，并继承前者的工具与配置。
- **依赖关系**：两个浏览器镜像都 `FROM` 本仓库构建的 Alpine 基础镜像（CI 按 `<仓库 slug>:<alpine 版本>` 解析 digest 钉住），不基于 Docker Hub 的官方 `alpine`；Dockerfile 的默认基座仍是官方 `alpine:${ALPINE_VERSION}`，只服务不依赖私有仓库的本地构建。`-headless` 不是发布变体，需要时用两个平台各自的 `Dockerfile.headless` 基于已发布镜像自行派生。
- **发布有先后**：两个平台各自按 `00:05 / 01:05 / 02:05` 起跑，但时区不同——CNB 按 Asia/Shanghai（北京 00:05 / 01:05 / 02:05），GitHub cron 只认 UTC（UTC 00:05 / 01:05 / 02:05 = 北京时间 08:05 / 09:05 / 10:05），两平台**不是同一时刻**。两侧都保证 Alpine 先产基座，Chromium 与 Firefox 各晚一小时、彼此错峰。基座标签缺失时浏览器构建直接失败，两个平台各自等待自己的基座，digest 互不通用。
- **标签同构**：两个平台、三个镜像都用同一套 5 标签契约：`<alpine 版本>` / `<major.minor>` / `latest` / `<版本>-linux-{amd64,arm64}`；Chromium 与 Firefox 分别挂在子路径 `/chromium`、`/firefox` 下，命名空间独立。`latest` 与 minor 只在基座同名标签已对齐时提升。详见各自的 `images-and-tags.md`。

## 快速使用

```bash
# 拉两个 registry 都行，标签规则一致
docker run --rm -it docker.cnb.cool/dtapp/alpine:latest sh
docker run --rm -it ghcr.io/dtapps/alpine:latest sh

# Chromium 镜像：无头浏览器（截图 / PDF / E2E）
docker run --rm docker.cnb.cool/dtapp/alpine/chromium:latest chromium --version
docker run --rm ghcr.io/dtapps/alpine/chromium:latest chromium --version

# Firefox 镜像：无头截图（输出目录挂到 /work）
docker run --rm --shm-size=1g -v "$PWD/out:/work" -w /work \
  docker.cnb.cool/dtapp/alpine/firefox:latest firefox --version
docker run --rm --shm-size=1g -v "$PWD/out:/work" -w /work \
  ghcr.io/dtapps/alpine/firefox:latest \
  firefox --headless --no-remote --profile /tmp/ff --screenshot /work/page.png https://example.com
```

作为基础镜像：

```dockerfile
FROM docker.cnb.cool/dtapp/alpine:latest
# 或
FROM ghcr.io/dtapps/alpine:latest
# Chromium 同理：ghcr.io/dtapps/alpine/chromium:latest
# Firefox 同理：ghcr.io/dtapps/alpine/firefox:latest
```

## GitHub Action（alpine-run）

仓库根目录还提供 [`action.yml`](action.yml)：一个**纯 composite action**，在原生 runner 上执行命令、导出 `KEY=VALUE` 环境变量、按需上传 artifact。它不拉镜像、不起容器、不调用 `docker run`，也不安装系统依赖；需要 Alpine 工具链或无头浏览器时仍应使用上面的发布镜像。

```yaml
- uses: dtapps/alpine@main # 生产建议钉 tag 或 commit SHA
  with:
    command: 'mkdir -p out && printf "hello\n" > out/hello.txt'
    env: |
      FOO=bar
    bin-dir: out
```

输入、迁移说明与维护约定见 [docs/github-action.md](docs/github-action.md)。

## 仓库结构

```text
action.yml                          # GitHub composite action（原生 runner 执行命令，不使用容器）
.cnb/
├── docker/
│   ├── Dockerfile.alpine           # Alpine 基础镜像
│   ├── Dockerfile.chromium         # Chromium 镜像
│   ├── Dockerfile.firefox          # Firefox 镜像
│   └── Dockerfile.headless         # Chromium 的本地派生配方：默认无头参数 + tini（CI 不发布）
├── scripts/
│   ├── build-alpine.sh             # Alpine 基础镜像构建
│   ├── build-chromium.sh           # Chromium 镜像构建（原生双架构 + 合并清单 + 5 标签）
│   ├── build-firefox.sh            # Firefox 镜像构建（原生双架构 + 合并清单 + 5 标签）
│   └── announce-build.sh           # 构建记录 Issue：刷新版本、版本变化时评论并 @构建播报员、周/月总结
├── workflows/
│   ├── build-alpine.yml            # Alpine 构建与推送（定时 + 手动按钮）
│   ├── build-chromium.yml          # Chromium 构建与推送（定时 + 手动按钮）
│   ├── build-firefox.yml           # Firefox 构建与推送（定时 + 手动按钮）
│   ├── sca.yml                     # 开源组件漏洞 / License / SBOM 扫描，结果推 IM
│   ├── code-review.yml             # 代码评审，结果推 IM
│   ├── cnb-sechook.yml             # 敏感信息扫描，结果推 IM
│   ├── code-security-config.yml    # 代码安全配置校验
│   ├── knowledge-base.yml          # 知识库构建（含 Issue 同步）
│   └── codewiki.yml                # Code Wiki 生成
├── annotation.json                 # CI 生成的镜像元数据（.gitignore 已排除）
├── annotation-chromium.json        # Chromium 镜像元数据（.gitignore 已排除）
├── annotation-firefox.json         # Firefox 镜像元数据（.gitignore 已排除）
└── web_trigger.yml                 # 三个镜像各一个手动按钮
.github/
├── docker/                         # GitHub 侧的 Dockerfile 副本（alpine / chromium / firefox；headless 仅派生用）
├── scripts/                        # GitHub 侧的构建脚本副本（build-alpine.sh / build-chromium.sh / build-firefox.sh）
├── workflows/
│   ├── build-alpine.yml            # GitHub 平台：构建并推送 ghcr.io/<owner>/<repo>
│   ├── build-chromium.yml          # GitHub 平台：构建并推送 ghcr.io/<owner>/<repo>/chromium
│   ├── build-firefox.yml           # GitHub 平台：构建并推送 ghcr.io/<owner>/<repo>/firefox
│   └── sync-labels.yml             # 从 dependabot.yml 自动同步 Issue 标签
├── annotation.json                 # CI 生成的镜像元数据（.gitignore 已排除）
├── annotation-chromium.json        # Chromium 镜像元数据（.gitignore 已排除）
├── annotation-firefox.json         # Firefox 镜像元数据（.gitignore 已排除）
└── dependabot.yml                  # GitHub Actions 与 Docker 基础镜像依赖更新
docs/
├── common/                         # 三个镜像共用的机制（流水线、标签、元数据、扫描、源、格式化）
├── alpine/                         # Alpine 基础镜像文档（README + index + 12 篇）
├── chromium/                       # Chromium 镜像文档（README + index + 12 篇）
├── firefox/                        # Firefox 镜像文档（README + index + 12 篇）
├── cnb.md                          # CNB 平台层说明（内置变量与地址来源、按钮、元数据）
├── github.md                       # GitHub Actions / GHCR 平台说明（副本的同步规则）
└── github-action.md                # 根目录 action.yml 的用法、输入与迁移
scripts/                            # 跨平台共享脚本（不随两份副本复制）
├── action/                         # action.yml 的 helper 脚本（resolve-paths / export-env）
├── ci/render-ci-notice.sh          # CNB 扫描/评审结果的 IM 通知正文渲染（企业微信/飞书/钉钉）
├── format.sh                       # make format 的实现（yamlfmt / markdownfmt / shfmt / dockerfmt）
├── get-build-time.sh               # 取构建时间
└── lib.sh                          # 共享 shell 函数库
```

## 镜像源

| 平台           | Alpine apk 源                                   |
|----------------|-------------------------------------------------|
| GitHub Actions | 直连官方 `dl-cdn.alpinelinux.org`，不设镜像加速 |
| CNB            | 腾讯云 `https://mirrors.cloud.tencent.com`      |

GitHub 的 hosted runner 在境外，直连官方源最快，这一侧的 Dockerfile 与构建脚本不设镜像加速；CNB 侧把 `dl-cdn.alpinelinux.org` 换成腾讯云（`main` + `community` 同源），APK 索引指纹也按实际使用的源计算，保证缓存键与装包层一致。本仓库不涉及 Go / APT / npm / pnpm / 下载源。细节见 [docs/alpine/mirrors.md](docs/alpine/mirrors.md)、[docs/chromium/mirrors.md](docs/chromium/mirrors.md) 与 [docs/firefox/mirrors.md](docs/firefox/mirrors.md)。

## 约定

- 提交前跑 `make format`（yamlfmt / markdownfmt / shfmt / dockerfmt）；范围包含 `.cnb/`、`.github/` 两侧的脚本、Dockerfile 与流水线配置。改了脚本再跑 `shellcheck -s sh <file>`。
- 标签是对外契约：改名或删除标签要先按各镜像 `images-and-tags.md` 里的兼容流程走；制品库列表里「多架构 / 单平台」和「压缩后 vs 解压后」的口径，见三个镜像 README 的「制品库列表里的标签与数字怎么读」一节。两个平台都使用 registry 缓存：CNB 每个镜像多一个 `buildcache` 缓存清单，GitHub 按架构拆成两个 `buildcache-<arch>`；它们不是可拉取的镜像标签。
- 两个平台的 Dockerfile 与脚本是两份副本（`.cnb/`、`.github/`）：改镜像内容、标签规则或冒烟断言时两处都要改；只改平台胶水时各改各的。平台层说明见 [docs/cnb.md](docs/cnb.md) 与 [docs/github.md](docs/github.md)。
- 根目录 `action.yml` 是独立的 GitHub composite action，不使用容器，也不属于上述两份副本；改它的输入或步骤契约时同步 [docs/github-action.md](docs/github-action.md) 即可。
- 安全报告走 [SECURITY.md](SECURITY.md)，贡献流程与硬性规则见 [CONTRIBUTING.md](CONTRIBUTING.md)。
- 文档入口：[docs/README.md](docs/README.md)。

## 仓库

| 平台    | 地址                             |
|---------|----------------------------------|
| CNB     | https://cnb.cool/dtapp/alpine    |
| GitHub  | https://github.com/dtapps/alpine |
| GitLab  | https://gitlab.com/dtapps/alpine |
| Gitee   | https://gitee.com/dtapps/alpine  |
| GitCode | https://gitcode.com/dtapp/alpine |

## 许可证

见 [LICENSE](LICENSE) 文件。

## Star 走势

<details>
<summary><b>点击展开查看图表</b></summary>

**CNB**

[![CNB Star 走势](https://commit.cool/stars/dtapp/alpine)](https://cnb.cool/dtapp/alpine)

**GitHub**

[![GitHub Star 走势](https://api.star-history.com/chart?repos=dtapps/alpine&type=date&legend=top-left)](https://www.star-history.com/?repos=dtapps%2Falpine&type=date&legend=top-left)

</details>

<!-- ## 下载量统计图

<details>
<summary><b>点击展开查看图表</b></summary>

[![下载量统计图](https://release-monitor.com/chart/dtapps/alpine.svg?stable=5)](https://release-monitor.com/#/dtapps/alpine)

</details> -->
