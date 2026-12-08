# 安全基线

> 扫描能力、门禁语义、`.scanignore`、凭证管理与依赖更新节奏是全仓库共用的，见 [扫描与安全基线（共享）](../common/security-and-scan.md)。本篇只写本镜像的攻击面与刻意取舍。

## 镜像内容面

| 面       | 现状                                                                                                                                                                                                                                                                               | 理由                                                                                                             |
|----------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------|
| 包来源   | 一次 `apk add` 显式装 6 个：`chromium`、`ca-certificates`、`font-freefont`、`fontconfig`、`tzdata`、`tini`；`glib`、`pango`、`gdk-pixbuf`、`gtk+3.0`、`nss`、`freetype`、`harfbuzz`、`libstdc++` 等 9 个由 `chromium` 的 `so:` 依赖自动带入；闭包 184 个包，全部来自 Alpine 官方源 | 不存在远程脚本管道喂 shell 的装法，也不从 GitHub 取二进制                                                        |
| 运行用户 | 默认 root；镜像预置 `chrome`（UID/GID 10001），但不切换 `USER`                                                                                                                                                                                                                     | 容器内以 root 运行 Chromium 必须由使用方带 `--no-sandbox`；下游写一行 `USER chrome` 即可切换。生产请自行评估沙箱 |
| 排障工具 | 跟随基座：有 `curl`、`netcat-openbsd`、`drill`、`git`、`tar`、`gzip`、`zip`、`unzip`，没有 `bind-tools`、`vim`、`python`                                                                                                                                                           | 工具集由 Alpine 基座统一提供，本镜像不额外加装也不削减；要更多工具请派生                                         |
| 体积     | 装包闭包实测（Alpine 3.24）：184 个包 / 761 MiB installed / 约 303 MiB 下载                                                                                                                                                                                                        | `chromium` 是大型 C++ 程序，还要拉 `gtk+3.0`、`pango`、`harfbuzz` 图形与文本栈，体积属于预期                     |
| 制品签名 | 未签名                                                                                                                                                                                                                                                                             | 强校验的替代手段是按 digest 固定拉取                                                                             |
| 层扫描   | 未接入                                                                                                                                                                                                                                                                             | 扫描覆盖 `Dockerfile` 里的依赖声明，不是镜像层内的二进制                                                         |
| 凭证     | 仓库内零凭证                                                                                                                                                                                                                                                                       | 见共享页「凭证只走 imports」                                                                                     |

容器内是 root、不内置启动参数是刻意选择：`--no-sandbox`、`--disable-dev-shm-usage` 取决于使用方环境（是否 root、`/dev/shm` 多大），写进基础镜像的 `ENTRYPOINT` 等于替下游决定启动方式，[CONTRIBUTING](../../CONTRIBUTING.md) 的硬性规则明确禁止。排障工具直接在基座那一套上沿用。

## 受控例外：自建 headless 镜像会固化启动参数

CI 发布的中性镜像不内置参数。仓库里的 `.cnb/docker/Dockerfile.headless` 是**派生配方**，不是发布契约：用它构建会得到 `ENV CHROMIUM_USER_FLAGS`（含 `--no-sandbox`）+ `tini` 当 PID 1 的镜像。

| 面       | 现状                                                    | 意味着什么                                     |
|----------|---------------------------------------------------------|------------------------------------------------|
| 沙箱     | 默认带 `--no-sandbox`（root 下不带直接报错）            | 只适合单租户、只抓可信站点的场景               |
| 可撤销   | `docker run -e CHROMIUM_USER_FLAGS=""` 清掉全部默认参数 | 需要沙箱时用中性镜像自己拼参数，或覆盖环境变量 |
| 适用边界 | 面向「自用、不想每次拼命令行」                          | 生产必须自行评估沙箱需求                       |

## 依赖数量与 CVE 节奏

- 闭包 184 个包各有 CVE 与修复节奏，SCA 条目数比纯 alpine 多一个数量级；全量报告只作基线，**不为让报告变绿去排除路径**。
- 本仓库不编译 Chromium，`chromium` 版本由所基于的 Alpine 分支仓库决定，跟进节奏等于上游节奏；`EXPECTED_CHROMIUM_MAJOR` 可在主版本跃迁时让构建显式失败。
- 每周一、三、五 `01:05` 重建 `latest`；装包层按 APK 索引指纹失效，上游一推补丁，下一次重建重跑 `apk add` 即带上。

钉在旧 digest 上的下游不会自动获得修复；要「既固定又跟进」，定期重钉 digest，而不是长期不重建。

## 相关文档

- [扫描与安全基线（共享）](../common/security-and-scan.md)
- [SECURITY](../../SECURITY.md)
- [CI 流水线](ci-pipeline.md)
- [维护手册](maintenance.md)
- [排错手册](troubleshooting.md)
