# 镜像地址与标签

> 镜像地址 `docker.cnb.cool/dtapp/alpine`。5 标签契约、基座对齐门禁、单平台派生、digest 固定与改名流程是全仓库共用的，见 [标签契约（共享）](../common/tags.md)；本篇只写本镜像的地址、`version` 入参与冒烟断言。

## 地址

| 平台   | 镜像地址                       | 流水线                               |
|--------|--------------------------------|--------------------------------------|
| CNB    | `docker.cnb.cool/dtapp/alpine` | `.cnb.yml` + `.cnb/workflows/`       |
| GitHub | `ghcr.io/dtapps/alpine`        | `.github/workflows/build-alpine.yml` |

标签名、提升顺序、冒烟断言两平台一致，但脚本与 Dockerfile 是两份副本（`.cnb/scripts/build-alpine.sh` 与 `.github/scripts/build-alpine.sh`），改标签规则时两份都要改。digest 不同——各 registry 各自构建、各自解析基座，不要跨平台比对。GitHub 侧细节见 [GitHub Actions 与 GHCR](../github.md)。

## 与其他镜像的关系

本镜像**是**基座，不是消费方：

- 两个浏览器镜像 `FROM` 本镜像的 `<alpine 版本>` 标签，CI 按 digest 钉住；
- 本镜像没有「基座对齐门禁」——它自己不叠在任何自建镜像上，`<major.minor>` 与 `latest` 只等冒烟通过；
- 所以发布顺序是「本镜像 → Chromium / Firefox」，定时任务也必须这个顺序。

## version 输入

`version` 是本镜像唯一比浏览器镜像多出来的能力：可以直接带 digest 做位级复现。

| 输入                        | 含义                                                     |
|-----------------------------|----------------------------------------------------------|
| 留空                        | 用 `Dockerfile` 的 `ARG ALPINE_VERSION`（当前 `latest`） |
| `latest`                    | 显式跟随上游最新稳定版，与留空等价                       |
| `3.25`                      | 跟随 3.25 分支的最新补丁（标签就是解析出的 3.25.x）      |
| `3.25.1`                    | 钉住某个 patch 作为基座（标签仍是解析出的实际版本）      |
| `3.25.1@sha256:<64 位 hex>` | 位级复现（审计、事故复盘）                               |
| 其它（`v3.25`、`3.25/` 等） | 拒绝，`exit 1`                                           |

```bash
case "${version}" in
  '' | latest) : ;;
  *)
    printf '%s' "${version}" \
      | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?(@sha256:[0-9a-f]{64})?$' \
      || die "version 只接受 latest / 3.25 / 3.25.1 / 3.25.1@sha256:<digest>，收到：${version}"
    ;;
esac
```

传 `latest` 不会让标签里出现 `latest`：`ALPINE_REF=latest` 只用于 `FROM`，产物标签与元数据用的是解析出的实际版本（如 `3.25.1`）。`version` 自带 digest 时，元数据里的 `base_digest` 会与它完全相同——`docker run` 与 `FROM` 拉的是同一份，属预期。

## 冒烟断言

`<major.minor>` 与 `latest` 只在全部通过后提升：

| 断言                                                                                             |
|--------------------------------------------------------------------------------------------------|
| `/etc/alpine-release` 前缀等于解析出的版本                                                       |
| `/etc/timezone` 为 `Asia/Shanghai`                                                               |
| `date +%z` 为 `+0800`                                                                            |
| `/etc/apk/repositories` 恰好 2 行                                                                |
| `curl` / `drill` / `git` / `nc` / `nslookup` / `openssl` / `sha256sum` / `shasum` 八个命令可执行 |
| OCI 标签 `version` 等于本次版本标签名                                                            |

任一项失败脚本 `exit 1`，`<major.minor>` 与 `latest` 停在上一份可用产物；`<alpine 版本>` 已在构建阶段推过，会被下一次成功构建覆盖。

## 按 digest 固定

```bash
DIGEST=$(docker buildx imagetools inspect \
  docker.cnb.cool/dtapp/alpine:latest --format '{{.Manifest.Digest}}')
docker pull "docker.cnb.cool/dtapp/alpine@${DIGEST}"
```

元数据里 `image_digest` 是本次 index digest、`image_version` 是版本、`built_at` 是构建时刻、`base_digest` 是当时的上游 `alpine:latest`——四个值合起来才够复现，见[构建元数据与徽章](metadata-and-badges.md)。长期留存必须自己抄走 digest。

## 相关文档

- [标签契约（共享）](../common/tags.md)
- [开始使用](getting-started.md)
- [CI 流水线](ci-pipeline.md)
- [构建元数据与徽章](metadata-and-badges.md)
- [安全策略](../../SECURITY.md)
