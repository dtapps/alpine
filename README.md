# Alpine 基础镜像 + Alpine + Chromium 镜像

[![CNB 定时构建](https://cnb.cool/dtapp/alpine/-/badge/git/latest/ci/status/crontab)](https://cnb.cool/dtapp/alpine/-/pipeline) [![CNB 流水线配置](https://cnb.cool/dtapp/alpine/-/badge/git/latest/ci/pipeline-as-code)](https://cnb.cool/dtapp/alpine/-/blob/main/.cnb.yml) [![CNB 漏洞扫描](https://cnb.cool/dtapp/alpine/-/badge/security/vulnerability/full/latest)](https://cnb.cool/dtapp/alpine/-/security) [![CNB 访问次数](https://commit.cool/badge/visit/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 拉取次数](https://commit.cool/badge/package/docker/pulls/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 星标](https://cnb.cool/dtapp/alpine/-/badge/star)](https://cnb.cool/dtapp/alpine) [![CNB 复刻](https://cnb.cool/dtapp/alpine/-/badge/fork)](https://cnb.cool/dtapp/alpine) [![CNB 主要语言](https://commit.cool/badge/language/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 许可证](https://commit.cool/badge/license/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 存储用量](https://commit.cool/badge/usage/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB Git 存储](https://commit.cool/badge/usage/git/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB LFS 存储](https://commit.cool/badge/usage/lfs/dtapp/alpine)](https://cnb.cool/dtapp/alpine) [![CNB 仓库年龄](https://commit.cool/badge/age/dtapp/alpine)](https://cnb.cool/dtapp/alpine)

[![GitHub Alpine 构建](https://github.com/dtapps/alpine/actions/workflows/build-alpine.yml/badge.svg)](https://github.com/dtapps/alpine/actions/workflows/build-alpine.yml) [![GitHub Chromium 构建](https://github.com/dtapps/alpine/actions/workflows/build-chromium.yml/badge.svg)](https://github.com/dtapps/alpine/actions/workflows/build-chromium.yml) [![GitHub 访问次数](https://visitor-badge.laobi.icu/badge?page_id=dtapps.alpine)](https://github.com/dtapps/alpine) [![GHCR Alpine 拉取次数](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fghcr-badge.elias.eu.org%2Fapi%2Fdtapps%2Falpine&query=downloadCount&label=GHCR%20Alpine%20%E6%8B%89%E5%8F%96&logo=docker&logoColor=white&color=2496ed)](https://github.com/dtapps/alpine/pkgs/container/alpine) [![GHCR Chromium 拉取次数](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fghcr-badge.elias.eu.org%2Fapi%2Fdtapps%2Falpine%25252Fchromium&query=downloadCount&label=GHCR%20Chromium%20%E6%8B%89%E5%8F%96&logo=docker&logoColor=white&color=2496ed)](https://github.com/dtapps/alpine/pkgs/container/alpine%2Fchromium) [![GitHub 星标](https://img.shields.io/github/stars/dtapps/alpine?label=%E6%98%9F%E6%A0%87)](https://github.com/dtapps/alpine) [![GitHub 复刻](https://img.shields.io/github/forks/dtapps/alpine?label=%E5%A4%8D%E5%88%BB)](https://github.com/dtapps/alpine) [![GitHub 主要语言](https://img.shields.io/github/languages/top/dtapps/alpine)](https://github.com/dtapps/alpine) [![GitHub 许可证](https://img.shields.io/github/license/dtapps/alpine?label=%E8%AE%B8%E5%8F%AF%E8%AF%81)](https://github.com/dtapps/alpine) [![GitHub 存储](https://img.shields.io/github/repo-size/dtapps/alpine?label=%E5%AD%98%E5%82%A8)](https://github.com/dtapps/alpine) [![GitHub 创建于](https://img.shields.io/github/created-at/dtapps/alpine?label=%E5%88%9B%E5%BB%BA%E4%BA%8E)](https://github.com/dtapps/alpine) [![GitHub 提交频率](https://img.shields.io/github/commit-activity/m/dtapps/alpine?label=%E6%8F%90%E4%BA%A4%E9%A2%91%E7%8E%87)](https://github.com/dtapps/alpine) [![GitHub 最近提交](https://img.shields.io/github/last-commit/dtapps/alpine?label=%E6%9C%80%E8%BF%91%E6%8F%90%E4%BA%A4)](https://github.com/dtapps/alpine) [![GitHub 贡献者](https://img.shields.io/github/contributors/dtapps/alpine?label=%E8%B4%A1%E8%B4%A1%E8%80%85)](https://github.com/dtapps/alpine)

<!-- [![GitLab 流水线](https://gitlab.com/dtapps/alpine/badges/main/pipeline.svg)](https://gitlab.com/dtapps/alpine/-/pipelines) [![GitLab 访问次数](https://hits.seeyoufarm.com/api/count/incr/badge.svg?url=https%3A%2F%2Fgitlab.com%2Fdtapps%2Falpine&count_bg=%23FC6D26&title_bg=%23555555&title=GitLab%20%E8%AE%BF%E9%97%AE%E6%AC%A1%E6%95%B0&edge_flat=false)](https://gitlab.com/dtapps/alpine) [![GitLab 星标](https://img.shields.io/gitlab/stars/88585265?label=%E6%98%9F%E6%A0%87)](https://gitlab.com/dtapps/alpine) [![GitLab 复刻](https://img.shields.io/gitlab/forks/88585265?label=%E5%A4%8D%E5%88%BB)](https://gitlab.com/dtapps/alpine) [![GitLab 许可证](https://img.shields.io/gitlab/license/88585265?label=%E8%AE%B8%E5%8F%AF%E8%AF%81)](https://gitlab.com/dtapps/alpine) [![GitLab 最近提交](https://img.shields.io/gitlab/last-commit/88585265?label=%E6%9C%80%E8%BF%91%E6%8F%90%E4%BA%A4)](https://gitlab.com/dtapps/alpine) [![GitLab 贡献者](https://img.shields.io/gitlab/contributors/88585265?label=%E8%B4%A1%E8%B4%A1%E8%80%85)](https://gitlab.com/dtapps/alpine) -->

本仓库用三套流水线构建两个自建镜像：CNB 推送到制品库（`docker.cnb.cool/dtapp/alpine`），GitHub Actions 推送到 GHCR（`ghcr.io/dtapps/alpine`），[GitLab CI](https://gitlab.com/dtapps/alpine/-/pipelines) 推送到 GitLab Container Registry（`registry.gitlab.com/dtapps/alpine`，脚本里仍由 `$CI_REGISTRY_IMAGE` 派生）。三个平台各维护一份 Dockerfile 与构建脚本（有意复制，不互相引用），标签契约保持一致；改镜像内容或标签规则时三份都要改，见 [docs/github.md](docs/github.md) 与 [docs/gitlab.md](docs/gitlab.md)。

## 两个镜像

| 镜像                             | CNB 地址                                | GitHub 地址（GHCR）              | GitLab 地址（Container Registry）            | Dockerfile（三份副本）                                                        | 文档                                      |
|----------------------------------|-----------------------------------------|----------------------------------|----------------------------------------------|-------------------------------------------------------------------------------|-------------------------------------------|
| Alpine 基础镜像                  | `docker.cnb.cool/dtapp/alpine`          | `ghcr.io/dtapps/alpine`          | `registry.gitlab.com/dtapps/alpine`          | `.cnb/docker/`、`.github/docker/`、`.gitlab/docker/` 下的 `Dockerfile.alpine` | [docs/alpine/](docs/alpine/README.md)     |
| Alpine + Chromium 无头浏览器镜像 | `docker.cnb.cool/dtapp/alpine/chromium` | `ghcr.io/dtapps/alpine/chromium` | `registry.gitlab.com/dtapps/alpine/chromium` | 同目录下的 `Dockerfile.chromium`（`Dockerfile.headless` 仅本地派生）          | [docs/chromium/](docs/chromium/README.md) |

GitLab 侧的地址由 `CI_REGISTRY_IMAGE` 派生，不写死在流水线里（fork、换 namespace 自动跟随）；本仓库实际是 `registry.gitlab.com/dtapps/alpine` 与 `registry.gitlab.com/dtapps/alpine/chromium`，对应项目 [gitlab.com/dtapps/alpine](https://gitlab.com/dtapps/alpine)。详见 [docs/gitlab.md](docs/gitlab.md)。

构建脚本同样是三份副本：CNB 用 `.cnb/scripts/build-*.sh`，GitHub 用 `.github/scripts/build-*.sh`，GitLab 用 `.gitlab/scripts/build-*.sh`。三侧的标签名、提升顺序、冒烟断言必须保持一致，平台胶水（触发器、缓存、元数据落地）各自维护。

**怎么区分这两个镜像**

- **定位不同**：前者是「进容器就能 `apk add` / `curl` / `drill` / `git` / `nc` 的调试基座」，几十 MB；后者是「容器里跑无头浏览器」的运行环境，数百 MB，并继承前者的工具与配置。
- **依赖关系**：Chromium 镜像 `FROM` 本仓库构建的 Alpine 基础镜像（CI 按 `<仓库 slug>:<alpine 版本>` 解析 digest 钉住），不基于 Docker Hub 的官方 `alpine`；Dockerfile 的默认基座仍是官方 `alpine:${ALPINE_VERSION}`，只服务不依赖私有仓库的本地构建。`-headless` 不再是发布变体，需要时用三个平台各自的 `Dockerfile.headless` 基于已发布镜像自行派生。
- **发布有先后**：三个平台定时对齐（CNB `00:05` / `01:05`；GitHub cron 是 UTC，换算成 `16:05 / 17:05 UTC` = 同时刻；GitLab 一条 schedule，cron 用 `5 0`/`5 1` 并在 Cron timezone 里选 `Asia/Shanghai`）。GitLab 的一条 schedule 会把 `build-alpine` → `build-chromium` 串在同一条流水线里，天然保证顺序；CNB / GitHub 分两条 cron（Alpine 先，Chromium 晚 1 小时）。基座标签缺失时 Chromium 构建直接失败，三个平台各自等待自己的基座，digest 互不通用。
- **标签同构**：三个平台、两个镜像都用同一套 5 标签契约：`<alpine 版本>` / `<major.minor>` / `latest` / `<版本>-linux-{amd64,arm64}`；Chromium 挂在子路径 `/chromium` 下，命名空间独立。`latest` 与 minor 只在基座同名标签已对齐时提升。详见各自的 `images-and-tags.md`。

## 快速使用

```bash
# 拉三个 registry 都行，标签规则一致
docker run --rm -it docker.cnb.cool/dtapp/alpine:latest sh
docker run --rm -it ghcr.io/dtapps/alpine:latest sh
docker run --rm -it registry.gitlab.com/dtapps/alpine:latest sh

# Chromium 镜像：无头浏览器（截图 / PDF / E2E）
docker run --rm docker.cnb.cool/dtapp/alpine/chromium:latest chromium --version
docker run --rm ghcr.io/dtapps/alpine/chromium:latest chromium --version
docker run --rm registry.gitlab.com/dtapps/alpine/chromium:latest chromium --version
```

作为基础镜像：

```dockerfile
FROM docker.cnb.cool/dtapp/alpine:latest
# 或
FROM ghcr.io/dtapps/alpine:latest
# 或（GitLab）
FROM registry.gitlab.com/dtapps/alpine:latest
# Chromium 同理：ghcr.io/dtapps/alpine/chromium:latest
```

## 仓库结构

```text
.cnb/
├── docker/
│   ├── Dockerfile.alpine           # Alpine 基础镜像
│   ├── Dockerfile.chromium         # Chromium 镜像（CI 唯一发布的镜像）
│   └── Dockerfile.headless         # 本地派生配方：默认无头参数 + tini（CI 不发布）
├── scripts/
│   ├── build-alpine.sh             # Alpine 基础镜像构建
│   ├── build-chromium.sh           # Chromium 镜像构建（一次多架构构建 + 5 标签）
│   └── announce-build.sh           # 构建记录 Issue：刷新版本、版本变化时评论并 @CodeBuddy、周/月总结
├── workflows/
│   ├── build-alpine.yml            # Alpine 构建与推送（定时 + 手动按钮）
│   ├── build-chromium.yml          # Chromium 构建与推送（定时 + 手动按钮）
│   ├── sca.yml                     # 开源组件漏洞 / License / SBOM 扫描，结果推 IM
│   ├── code-review.yml             # 代码评审，结果推 IM
│   ├── cnb-sechook.yml             # 敏感信息扫描，结果推 IM
│   ├── code-security-config.yml    # 代码安全配置校验
│   ├── knowledge-base.yml          # 知识库构建（含 Issue 同步）
│   └── codewiki.yml                # Code Wiki 生成
├── annotation.json                 # CI 生成的镜像元数据（.gitignore 已排除）
├── annotation-chromium.json        # Chromium 镜像元数据（.gitignore 已排除）
└── web_trigger.yml                 # 两个镜像各一个手动按钮
.github/
├── docker/                         # GitHub 侧的 Dockerfile 副本（alpine / chromium；headless 仅派生用）
├── scripts/                        # GitHub 侧的构建脚本副本（build-alpine.sh / build-chromium.sh）
├── workflows/
│   ├── build-alpine.yml            # GitHub 平台：构建并推送 ghcr.io/<owner>/<repo>
│   ├── build-chromium.yml          # GitHub 平台：构建并推送 ghcr.io/<owner>/<repo>/chromium
│   └── sync-labels.yml             # 从 dependabot.yml 自动同步 Issue 标签
├── annotation.json                 # CI 生成的镜像元数据（.gitignore 已排除）
├── annotation-chromium.json        # Chromium 镜像元数据（.gitignore 已排除）
└── dependabot.yml                  # GitHub Actions 与 Docker 基础镜像依赖更新
.gitlab/
├── docker/                         # GitLab 侧的 Dockerfile 副本（alpine / chromium；headless 仅派生用）
├── scripts/                        # GitLab 侧的构建脚本副本（build-alpine.sh / build-chromium.sh）
├── workflows/
│   ├── build-alpine.yml            # build-alpine job（stage: alpine）
│   └── build-chromium.yml          # build-chromium job（stage: chromium，needs build-alpine）
├── annotation.json                 # CI 生成的镜像元数据（.gitignore 已排除）
└── annotation-chromium.json        # Chromium 镜像元数据（.gitignore 已排除）
.gitlab-ci.yml                      # 根入口：workflow / stages / variables / .docker-build 共享片段
docs/
├── alpine/                         # Alpine 基础镜像文档（README + index + 12 篇）
├── chromium/                       # Chromium 镜像文档（README + index + 12 篇）
├── cnb.md                          # CNB 平台层说明（内置变量与地址来源、按钮、元数据）
├── github.md                       # GitHub Actions / GHCR 平台说明（副本的同步规则）
└── gitlab.md                       # GitLab CI / Container Registry 平台说明
scripts/                            # 跨平台共享脚本（不随三份副本复制）
├── ci/render-ci-notice.sh          # CNB 扫描/评审结果的 IM 通知正文渲染（企业微信/飞书/钉钉）
├── format.sh                       # make format 的实现（yamlfmt / markdownfmt / shfmt / dockerfmt）
├── get-build-time.sh               # 取构建时间
└── lib.sh                          # 共享 shell 函数库
```

## 镜像源

| 平台           | Alpine apk 源                                   |
|----------------|-------------------------------------------------|
| GitHub Actions | 直连官方 `dl-cdn.alpinelinux.org`，不设镜像加速 |
| GitLab CI      | 直连官方 `dl-cdn.alpinelinux.org`，不设镜像加速 |
| CNB            | 腾讯云 `https://mirrors.cloud.tencent.com`      |

GitHub 与 GitLab 的 hosted runner 都在境外，直连官方源最快，这两侧的 Dockerfile 与构建脚本都不设镜像加速；CNB 侧把 `dl-cdn.alpinelinux.org` 换成腾讯云（`main` + `community` 同源），APK 索引指纹也按实际使用的源计算，保证缓存键与装包层一致。本仓库不涉及 Go / APT / npm / pnpm / 下载源。细节见 [docs/alpine/mirrors.md](docs/alpine/mirrors.md) 与 [docs/chromium/mirrors.md](docs/chromium/mirrors.md)。

## 约定

- 提交前跑 `make format`（yamlfmt / markdownfmt / shfmt / dockerfmt）与 `make lint-shell`；范围包含 `.cnb/`、`.github/`、`.gitlab/` 三侧的脚本、Dockerfile 与流水线配置。
- 标签是对外契约：改名或删除标签要先按各镜像 `images-and-tags.md` 里的兼容流程走；制品库列表里「多架构 / 单平台」和「压缩后 vs 解压后」的口径，见两个镜像 README 的「制品库列表里的标签与数字怎么读」一节。三个平台都使用 registry 缓存，列表里会各多一个 `buildcache` 缓存清单，它不是可拉取的镜像标签。
- 三个平台的 Dockerfile 与脚本是三份副本（`.cnb/`、`.github/`、`.gitlab/`）：改镜像内容、标签规则或冒烟断言时三处都要改；只改平台胶水时各改各的。平台层说明见 [docs/cnb.md](docs/cnb.md)、[docs/github.md](docs/github.md) 与 [docs/gitlab.md](docs/gitlab.md)。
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

## 下载量统计图

<details>
<summary><b>点击展开查看图表</b></summary>

[![下载量统计图](https://release-monitor.com/chart/dtapps/alpine.svg?stable=5)](https://release-monitor.com/#/dtapps/alpine)

</details>
