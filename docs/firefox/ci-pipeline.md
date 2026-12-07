# CI 流水线

> 三条构建流水线的共同机制（`include` 组织、单文件锚点、imports/source、runner、插件、按钮、两平台定时表）见 [CI 与定时任务（共享）](../common/ci-and-schedules.md)。本篇只讲 Firefox 镜像这一条。

## 入口

| 入口        | 事件                                                | 位置                                  |
|-------------|-----------------------------------------------------|---------------------------------------|
| 手动按钮    | `web_trigger_build_firefox`                         | `.cnb/workflows/build-firefox.yml`    |
| 定时任务    | `'crontab: 5 2 * * 1,3,5'`（周一/三/五 北京 02:05） | 同上，挂在 `main` 下                  |
| GitHub 手动 | `workflow_dispatch`                                 | `.github/workflows/build-firefox.yml` |
| GitHub 定时 | `cron: '5 2 * * *'`（UTC 02:05）                    | 同上                                  |

定时任务恒取基座 `latest`；Chromium 与 Firefox 两条流水线互不依赖，只共同依赖基座。

## 三条 pipeline 与构建流程（10 步）

同一个事件并行起三条 pipeline，`STAGE` / `ARCH` 决定每条跑到哪一段：

| pipeline              | Runner              | env                      |
|-----------------------|---------------------|--------------------------|
| `build-firefox-amd64` | `cnb:arch:amd64`    | `STAGE=build ARCH=amd64` |
| `build-firefox-arm64` | `cnb:arch:arm64:v8` | `STAGE=build ARCH=arm64` |
| `build-firefox-merge` | `cnb:arch:amd64`    | `STAGE=merge`            |

| #  | 步骤                    | 做什么                                                                                                       |
|----|-------------------------|--------------------------------------------------------------------------------------------------------------|
| 1  | `version` 校验          | 去空白与不可打印字符，空值回落 `latest`，白名单校验 Alpine 版本号                                            |
| 2  | 主版本断言              | `expected_firefox_major` 为空不加参数；数字转 `--build-arg`；`any` 跳过                                      |
| 3  | 登录                    | `docker login`，凭证来自 `imports`                                                                           |
| 4  | buildx 自检             | `version` / `inspect`，探测是否支持 `--provenance`                                                           |
| 5  | 解析基座                | 选 `<仓库 slug>:latest` / `:3.25` / `:3.25.1` → 读 `/etc/alpine-release` → 取 index digest（三条各解析一次） |
| 6  | 原生单架构构建（build） | `--platform linux/<arch> --push`，只推 `<alpine 版本>-linux-<arch>`；缓存按架构拆开；成功后 `cnb:resolve`    |
| 7  | 合并清单（merge）       | 两个 `cnb:await` 等齐，把两份单架构清单拼成多架构清单，`PUT` 成 `<alpine 版本>`                              |
| 8  | 冒烟 + 标签校验         | `firefox --version`、`--screenshot` 生成 PNG、时区；校验 OCI `base.name` / `version`                         |
| 9  | 提升 minor / latest     | 仅当基座同名标签已指向本次基座 digest 时提升；否则跳过并打日志                                               |
| 10 | 汇总元数据              | 写 `.cnb/annotation-firefox.json`（`firefox_*` 键）                                                          |

两个架构都在自己的原生 Runner 上构建，不用 QEMU；任一架构失败时它的 `cnb:resolve` 不执行，merge 的两个 `cnb:await` 等不到 key，由死锁检测终止，`latest` / minor 不提升。

## version 与主版本断言

`version` 填的是 **Alpine 版本**（如 `3.25` / `3.25.1`），不是 Firefox 版本：

| 输入                      | 结果                                         |
|---------------------------|----------------------------------------------|
| 留空 / `latest`           | 基座取 `<仓库 slug>:latest`                  |
| `3.25` / `3.25.1`         | 只用于选基座标签；产物版本用解析出的实际版本 |
| `161`（Firefox 主版本）   | `exit 1`：没有小版本号，一眼看出填错对象     |
| `v3.25` / `edge` / `main` | `exit 1`                                     |

`expected_firefox_major` 只拦主版本跃迁：填数字后构建期断言 `firefox --version`，不符显式失败；填 `any` 或留空不校验。定时任务不传该值，上游换主版本不会让定时构建变红。

## 冒烟与失败排查

| 症状                                  | 常见原因                                                  | 先看哪里                   |
|---------------------------------------|-----------------------------------------------------------|----------------------------|
| `❌ version 只接受…`                  | 填了 Firefox 版本号或非 Alpine 版本号                     | 构建日志第一行             |
| `❌ 找不到基座 <仓库 slug>:<version>` | 基座流水线还没产出该标签，或手动版本在基座侧从未构建过    | 先跑 build-alpine          |
| 构建长时间停在 `apk add`              | Firefox 与图形依赖合计数百 MB，首次无缓存下载慢           | 包下载进度                 |
| 单平台标签缺失                        | 该架构的 build pipeline 没推成功，或 attestation 没关     | 「取不到单架构清单」日志   |
| merge 停在 `cnb:await`                | 某个架构的 build 失败，没执行 `cnb:resolve`               | 先看失败的那条 build       |
| 冒烟失败                              | 截图命令 / profile 路径错误，或图形依赖缺失               | 冒烟步骤输出               |
| 主版本断言失败                        | 上游升了 Firefox 主版本，与 `expected_firefox_major` 不符 | 用新主版本覆盖，或传 `any` |

缓存、attestation、完整 buildx 命令见[构建与本地复现](build.md)；通用失败见共享页。

## 相关文档

- [CI 与定时任务（共享）](../common/ci-and-schedules.md)
- [镜像与标签](images-and-tags.md)
- [构建与本地复现](build.md)
- [元数据与徽章](metadata-and-badges.md)
- [安全基线](security-baseline.md)
