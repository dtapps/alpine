# CI 流水线

> 三条构建流水线的共同机制（`include` 组织、单文件锚点、imports/source、runner、插件、按钮、两平台定时表）见 [CI 与定时任务（共享）](../common/ci-and-schedules.md)。本篇只讲 Alpine 基础镜像这一条。

## 入口

| 入口        | 事件                                 | 位置                                 |
|-------------|--------------------------------------|--------------------------------------|
| 手动按钮    | `web_trigger_build_alpine`           | `.cnb/workflows/build-alpine.yml`    |
| 定时任务    | `'crontab: 5 0 * * *'`（北京 00:05） | 同上，挂在 `main` 下                 |
| GitHub 手动 | `workflow_dispatch`                  | `.github/workflows/build-alpine.yml` |
| GitHub 定时 | `cron: '5 0 * * *'`（UTC 00:05）     | 同上                                 |

定时任务没有按钮输入，`version` 传不了，等价于留空：走 Dockerfile 默认的 `alpine:latest`。

## 构建链路（12 段）

```text
0.  环境变量自检                 CNB_DOCKER_REGISTRY / CNB_REPO_SLUG_LOWERCASE / CNB_TOKEN* 缺一即失败
1.  version 白名单校验           空|latest → 跟随 Dockerfile；也可 3.25 / 3.25.1 / 3.25.1@sha256:<64hex>
2.  基座引用                     version 入参，或 Dockerfile 的 ARG ALPINE_VERSION（默认 latest）
3.  解析基座版本与 digest         一次性容器读 /etc/alpine-release → ALPINE_REAL；imagetools 取 BASE_DIGEST
4.  时间戳与标签                 STAMP=${ALPINE_REAL}（标签即 alpine 版本号）；MINOR=major.minor
5.  登录                         docker login --password-stdin；trap 退出时删 ~/.docker/config.json
6.  buildx 自检                  version / inspect 确认内置 builder 可用
7.  一次多架构构建               --platform linux/amd64,linux/arm64 --push，只打 -t ${IMAGE}:${STAMP}
                                 build-arg：ALPINE_VERSION / IMAGE_VERSION / VCS_REF / BUILD_DATE / BASE_DIGEST / APK_INDEX_DIGEST
                                 cache：type=registry,ref=${IMAGE}:buildcache,mode=min
8.  单平台标签                   派生 ${STAMP}-linux-amd64 / -linux-arm64
9.  冒烟测试                     pull 后 amd64 起容器跑六项断言
10. 提升                         先 minor，再 latest，都指向 ${STAMP}
11. 元数据                       取 index digest 与各平台层体积，写 .cnb/annotation.json
```

第 3 段是关键：`latest` 只用于 `FROM`，写进标签的是读出来的 `/etc/alpine-release`（如 `3.25.1`）。解析失败直接退出，不会带着未知版本继续构建。

`set -eu` 从第一行生效，任何一步失败立即中止——这是「冒烟失败不会顺带提升 `latest`」的前提。

## version 输入

| 输入                        | 含义                                                     |
|-----------------------------|----------------------------------------------------------|
| 留空                        | 用 `Dockerfile` 的 `ARG ALPINE_VERSION`（当前 `latest`） |
| `latest`                    | 显式跟随上游最新稳定版，与留空等价                       |
| `3.25`                      | 跟随 3.25 分支的最新补丁                                 |
| `3.25.1`                    | 钉住某个 patch 作为基座（标签仍是解析出的实际版本）      |
| `3.25.1@sha256:<64 位 hex>` | 位级复现                                                 |
| 其它                        | 拒绝，`exit 1`                                           |

传 `latest` 不会让标签里出现 `latest`；产物始终有确定版本号。

## 冒烟断言

| 断言                                          | 防的是什么                                     |
|-----------------------------------------------|------------------------------------------------|
| `/etc/alpine-release` 前缀为 `${ALPINE_REAL}` | 解析出的版本与真正拉到的基座不一致             |
| `cat /etc/timezone` 为 `Asia/Shanghai`        | 时区文件没落盘，或 `tzdata` 被误删             |
| `date +%z` 为 `+0800`                         | 只写了 `/etc/timezone` 却漏了 `/etc/localtime` |
| `/etc/apk/repositories` 2 行                  | 换源脚本写坏文件，或上游改动了仓库列表         |
| `curl`/`drill`/`git`/`nc`/`nslookup` 可执行   | 包名写错后构建仍成功                           |
| OCI 标签 `version` 等于 `${STAMP}`            | `--build-arg IMAGE_VERSION` 没传对             |

## 本镜像的失败排查

| 症状                      | 常见原因                                                                 | 先看哪里                   |
|---------------------------|--------------------------------------------------------------------------|----------------------------|
| 脚本报 version 非法       | 输入不是 latest / `3.25` / `3.25.1` / digest 形式（如 `v3.25`、`3.25/`） | 白名单校验的报错输出       |
| 解析不到基座版本          | 一次性容器拉不到 `alpine:latest`，或 `/etc/alpine-release` 读不到        | 第 3 段的「无法解析」报错  |
| 冒烟失败、`latest` 没更新 | 版本前缀、时区、源行数、命令缺失或 OCI 标签 `version` 不符               | 冒烟步骤的断言输出         |
| 徽章显示 `unknown`        | 元数据解析失败（体积记 `-1`）或 digest 未取到                            | 日志里的「体积解析失败」行 |

其余通用失败（按钮无反应、基座缺失、buildx bootstrap）见共享页。

## 相关文档

- [CI 与定时任务（共享）](../common/ci-and-schedules.md)
- [镜像与标签](images-and-tags.md)
- [构建与本地复现](build.md)
- [元数据与徽章](metadata-and-badges.md)
- [安全基线](security-baseline.md)
