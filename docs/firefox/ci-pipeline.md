# CI 流水线

> 三条构建流水线的共同机制（`include` 组织、单文件锚点、imports/source、runner、插件、按钮、两平台定时表）见 [CI 与定时任务（共享）](../common/ci-and-schedules.md)。本篇只讲 Firefox 镜像这一条。

## 入口

| 入口        | 事件                                 | 位置                                  |
|-------------|--------------------------------------|---------------------------------------|
| 手动按钮    | `web_trigger_build_firefox`          | `.cnb/workflows/build-firefox.yml`    |
| 定时任务    | `'crontab: 5 2 * * *'`（北京 02:05） | 同上，挂在 `main` 下                  |
| GitHub 手动 | `workflow_dispatch`                  | `.github/workflows/build-firefox.yml` |
| GitHub 定时 | `cron: '5 2 * * *'`（UTC 02:05）     | 同上                                  |

定时任务恒取基座 `latest`；Chromium 与 Firefox 两条流水线互不依赖，只共同依赖基座。

## 构建流程（10 步）

| #  | 步骤                | 做什么                                                                                     |
|----|---------------------|--------------------------------------------------------------------------------------------|
| 1  | `version` 校验      | 去空白与不可打印字符，空值回落 `latest`，白名单校验 Alpine 版本号                          |
| 2  | 主版本断言          | `expected_firefox_major` 为空不加参数；数字转 `--build-arg`；`any` 跳过                    |
| 3  | 登录                | `docker login`，凭证来自 `imports`                                                         |
| 4  | buildx 自检         | `version` / `inspect`，探测是否支持 `--provenance`                                         |
| 5  | 解析基座            | 选 `<仓库 slug>:latest` / `:3.25` / `:3.25.1` → 读 `/etc/alpine-release` → 取 index digest |
| 6  | 一次多架构构建      | `--platform linux/amd64,linux/arm64 --push`，只打 `<alpine 版本>` 一个标签                 |
| 7  | 单平台标签          | 从 manifest list 取平台清单 digest，`imagetools create` 到 `<版本>-linux-<arch>`           |
| 8  | 冒烟 + 标签校验     | `firefox --version`、`--screenshot` 生成 PNG、时区；校验 OCI `base.name` / `version`       |
| 9  | 提升 minor / latest | 仅当基座同名标签已指向本次基座 digest 时提升；否则跳过并打日志                             |
| 10 | 汇总元数据          | 写 `.cnb/annotation-firefox.json`（`firefox_*` 键）                                        |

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

| 症状                                  | 常见原因                                                  | 先看哪里                      |
|---------------------------------------|-----------------------------------------------------------|-------------------------------|
| `❌ version 只接受…`                  | 填了 Firefox 版本号或非 Alpine 版本号                     | 构建日志第一行                |
| `❌ 找不到基座 <仓库 slug>:<version>` | 基座流水线还没产出该标签，或手动版本在基座侧从未构建过    | 先跑 build-alpine             |
| 构建长时间停在 `apk add`              | Firefox 与图形依赖合计数百 MB，首次无缓存下载慢           | 包下载进度                    |
| 单平台标签缺失                        | 某架构清单 digest 取不到，或 attestation 没关             | 「取不到平台清单 digest」日志 |
| 冒烟失败                              | 截图命令 / profile 路径错误，或图形依赖缺失               | 冒烟步骤输出                  |
| 主版本断言失败                        | 上游升了 Firefox 主版本，与 `expected_firefox_major` 不符 | 用新主版本覆盖，或传 `any`    |

缓存、attestation、完整 buildx 命令见[构建与本地复现](build.md)；通用失败见共享页。

## 相关文档

- [CI 与定时任务（共享）](../common/ci-and-schedules.md)
- [镜像与标签](images-and-tags.md)
- [构建与本地复现](build.md)
- [元数据与徽章](metadata-and-badges.md)
- [安全基线](security-baseline.md)
