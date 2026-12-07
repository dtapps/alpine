# 安全基线

> 扫描能力、门禁语义、`.scanignore`、凭证管理与依赖更新节奏是全仓库共用的，见 [扫描与安全基线（共享）](../common/security-and-scan.md)。本篇只写本镜像的攻击面与刻意取舍。

## 镜像内容面

| 面       | 现状                                                                                                                                                                                                                                                                                        | 理由                                                                                                                                   |
|----------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------|
| 包来源   | 一次 `apk add` 显式装 6 个：`firefox`、`ca-certificates`、`font-freefont`、`fontconfig`、`tzdata`、`tini`；`glib`、`pango`、`gdk-pixbuf`、`gtk+3.0`、`nss`、`freetype`、`harfbuzz`、`libstdc++`、`ffmpeg-libavcodec` 等 51 个直接依赖由 `firefox` 的 `so:` 自动带入；全部来自 Alpine 官方源 | 不存在远程脚本管道喂 shell 的装法，也不从 GitHub 取二进制                                                                              |
| 运行用户 | 默认 root；镜像预置 `firefox`（UID/GID 10001、家目录 `/home/firefox`、`/work`），但不切换 `USER`                                                                                                                                                                                            | 无头 Firefox 在容器里以 root 运行通常需要 `MOZ_DISABLE_CONTENT_SANDBOX=1` 排障；下游写一行 `USER firefox` 即可切换。生产请自行评估沙箱 |
| 排障工具 | 跟随基座：有 `curl`、`netcat-openbsd`、`drill`、`git`，没有 `bind-tools`、`vim`、`python`                                                                                                                                                                                                   | 工具集由 Alpine 基座统一提供，本镜像不额外加装也不削减；要更多工具请派生                                                               |
| 体积     | 装包闭包实测（Alpine 3.25 / x86_64）：51 个直接依赖 / 265.4 MiB installed / 98.2 MiB 下载                                                                                                                                                                                                   | `firefox` 是大型 C++ 程序，还要拉 `gtk+3.0`、`pango`、`harfbuzz` 图形与文本栈，体积属于预期                                            |
| 制品签名 | 未签名                                                                                                                                                                                                                                                                                      | 强校验的替代手段是按 digest 固定拉取                                                                                                   |
| 层扫描   | 未接入                                                                                                                                                                                                                                                                                      | 扫描覆盖 `Dockerfile` 里的依赖声明，不是镜像层内的二进制                                                                               |
| 凭证     | 仓库内零凭证                                                                                                                                                                                                                                                                                | 见共享页「凭证只走 imports」                                                                                                           |

容器内是 root、不内置启动参数是刻意选择：`--headless`、`--profile`、是否禁用内容沙箱取决于使用方环境，写进基础镜像的 `ENTRYPOINT` 等于替下游决定启动方式，[CONTRIBUTING](../../CONTRIBUTING.md) 的硬性规则明确禁止。Firefox **不认** Chromium 的 `--no-sandbox` / `--disable-dev-shm-usage`，照搬不会生效。

## 受控例外：自建 headless 镜像会固化启动参数

CI 发布的中性镜像不内置参数。需要「默认无头 + 优雅收尸」的下游自己写一个很短的派生镜像（Firefox 没有像 Chromium 那样的 `Dockerfile.headless` 配方）：

```dockerfile
FROM docker.cnb.cool/dtapp/alpine/firefox:latest
ENV MOZ_HEADLESS=1
ENTRYPOINT ["/sbin/tini", "--", "firefox"]
```

参数没有新增供应链信任面，但改变了运行时安全默认值：覆盖 `ENTRYPOINT` 或 `MOZ_HEADLESS=0` 即回到可交互状态；生产仍需自行评估内容沙箱与网络权限。

## 依赖数量与 CVE 节奏

- 51 个直接依赖 + 传递依赖各有 CVE 与修复节奏，SCA 条目数比纯 alpine 多一个数量级；全量报告只作基线，**不为让报告变绿去排除路径**。
- 本仓库不编译 Firefox，`firefox` 版本由所基于的 Alpine 分支仓库决定；`EXPECTED_FIREFOX_MAJOR` 可在主版本跃迁时让构建显式失败。
- 每周一、三、五 `02:05` 重建 `latest`；装包层按 APK 索引指纹失效，上游一推补丁，下一次重建重跑 `apk add` 即带上。
- `firefox` 位于 **community** 仓库，community 只维护到「下一个 stable 发布」，之后该分支的 firefox 就冻住了（3.20/3.21/3.22 分别停在 132/136/142，3.20 已 EOL）。长期停在老 Alpine 分支等于把浏览器 CVE 锁死——`version` 只能选 Alpine 分支，不能用来挑 Firefox 版本。

钉在旧 digest 上的下游不会自动获得修复；要「既固定又跟进」，定期重钉 digest，而不是长期不重建。

## 报告渲染问题

请说明是否以 root 运行、是否设置 `MOZ_DISABLE_CONTENT_SANDBOX`、`/dev/shm` 大小与完整启动参数，否则很难区分「镜像缺依赖」与「运行参数不对」，排查路径见[排错手册](troubleshooting.md)。

## 相关文档

- [扫描与安全基线（共享）](../common/security-and-scan.md)
- [SECURITY](../../SECURITY.md)
- [CI 流水线](ci-pipeline.md)
- [维护手册](maintenance.md)
- [排错手册](troubleshooting.md)
