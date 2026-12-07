# 镜像地址与标签

> 镜像地址 `docker.cnb.cool/dtapp/alpine/chromium`。5 标签契约、基座对齐门禁、单平台派生、digest 固定与改名流程见 [标签契约（共享）](../common/tags.md)；本篇只写本镜像的地址、`version` 映射、与基座的关系和已停发的变体。

## 地址

| 平台   | 镜像地址                                | 流水线                                 |
|--------|-----------------------------------------|----------------------------------------|
| CNB    | `docker.cnb.cool/dtapp/alpine/chromium` | `.cnb.yml` + `.cnb/workflows/`         |
| GitHub | `ghcr.io/dtapps/alpine/chromium`        | `.github/workflows/build-chromium.yml` |

标签名、提升顺序、冒烟断言两平台一致，但脚本与 Dockerfile 是两份副本（`.cnb/scripts/build-chromium.sh` 与 `.github/scripts/build-chromium.sh`），改标签规则时两份都要改。digest 不同——各 registry 各自构建、各自解析基座。

## 版本号从哪来

`version` 只决定「选哪个基座标签」，不直接进产物标签：

| 输入            | 基座引用              | 产物标签（以基座实际 3.25.1 为例）        |
|-----------------|-----------------------|-------------------------------------------|
| 留空 / `latest` | `dtapp/alpine:latest` | `3.25.1`、`3.25`、`latest`                |
| `3.25`          | `dtapp/alpine:3.25`   | `3.25.1`、`3.25`；`latest` 视基座对齐情况 |
| `3.25.1`        | `dtapp/alpine:3.25.1` | `3.25.1`、`3.25`；`latest` 视基座对齐情况 |

脚本解析出实际版本后，会再确认 `dtapp/alpine:<实际版本>` 这个版本标签存在，然后钉住它的 digest 构建。**基座不存在就直接失败，不会退回官方 alpine。**

`version` 只接受 `latest` 或 `3.25` / `3.25.1` 这类 Alpine 版本号；Chromium 版本号（如 `155.0.8059.84`）会被直接拒绝。它也不能指定「装某个旧版 Chromium」——chromium 包由该 Alpine 分支的仓库决定。

## 与 Alpine 基座的关系

- Chromium 镜像 `FROM` 本仓库构建的 `alpine`（`dtapp/alpine:<alpine 版本>`），CI 按 digest 钉住；不是 Docker Hub 的官方 `alpine`。
- Dockerfile 里的 `ARG CHROMIUM_BASE_IMAGE=alpine:${ALPINE_VERSION}` 只是**不依赖私有仓库的本地构建默认值**。CI 一定用 `--build-arg` 覆盖它；基座不存在时构建失败，不会静默退回官方镜像。
- 「基于」不意味着共享标签或 digest：基座层在构建时被复制进 Chromium 镜像，两边各自独立发布。基座 `latest` 每周一、三、五 `00:05` 刷新，Chromium `01:05` 才重建；如果 Chromium 流水线没跑，它里面的 Alpine 层就还是旧的那份。
- 每次构建都会校验 OCI 标签 `org.opencontainers.image.base.name` 等于本次解析的基座引用、`org.opencontainers.image.version` 等于解析出的实际版本，校验不过直接失败。

## 变体与缓存标签

以前一次构建会推三套变体（default / `-cjk` / `-headless`），现在：

- **`-cjk` / `-headless` 不再发布**。需要中文字体或内置无头参数时自行派生：

  ```bash
  # 中文字体：多 88.8 MiB
  docker build -f .cnb/docker/Dockerfile.chromium \
    --build-arg WITH_CJK=1 -t my-chromium:cjk .

  # 默认无头参数 + tini：基于已发布的 chromium 叠一层
  docker build -f .cnb/docker/Dockerfile.headless \
    --build-arg BASE_IMAGE=docker.cnb.cool/dtapp/alpine/chromium:latest \
    -t my-chromium:headless .
  ```
- **`buildcache` 是缓存清单，不是镜像标签**：CNB 写 `<镜像>:buildcache`，GitHub 按架构写 `<镜像>:buildcache-<arch>`，供下一次构建命中。装包层的缓存键里带 APK 索引指纹，索引不变才命中，任何包升级都会重跑 `apk add`。
- 默认镜像仍然**不含任何 CJK 字形**：`font-freefont` 实测 12 个 `.otf` 的 cmap 里汉字/假名/谚文码位为 0。要中文必须自行构建 `WITH_CJK=1`，或在派生镜像里 `apk add font-noto-cjk`。

### 旧标签怎么迁移

本次是破坏性切换，没有双写期：

| 旧标签                                   | 现在怎么办                                                                   |
|------------------------------------------|------------------------------------------------------------------------------|
| `latest-cjk` / `<version>-cjk`           | 用 `--build-arg WITH_CJK=1` 自行构建，或在派生镜像里装 CJK 字体              |
| `latest-headless` / `<version>-headless` | 用 `.cnb/docker/Dockerfile.headless` 自行构建，或自己加 `ENV` / `ENTRYPOINT` |
| `latest-linux-amd64` 等单平台旧名        | 改用 `latest` / `<版本>`（多架构），或 `<版本>-linux-<arch>`                 |
| `buildcache*`                            | 不需要替代：缓存清单不是可拉取的镜像                                         |

`<version>` 的语义也变了：以前它等于你填的基座标签（如 `3.25`），现在它等于解析出的实际 Alpine 版本（如 `3.25.1`）。`3.25` 仍然存在，作为滚动 minor 标签继续移动。

## 按 digest 固定

```bash
DIGEST=$(docker buildx imagetools inspect \
  docker.cnb.cool/dtapp/alpine/chromium:latest --format '{{.Manifest.Digest}}')
docker pull "docker.cnb.cool/dtapp/alpine/chromium@${DIGEST}"
```

`chromium_image_digest` 元数据记录的就是这次构建的 index digest；`chromium_image_version` 说明它是哪个 Alpine 版本。需要确认里面是哪个 Chromium：

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/chromium:latest \
  cat /usr/share/alpine-chromium/VERSION
```

Chromium 版本由 Alpine 分支仓库决定，标签表达不了；固定浏览器版本只能按 digest 拉取。

## 相关文档

- [标签契约（共享）](../common/tags.md)
- [CI 流水线](ci-pipeline.md)
- [构建与本地复现](build.md)
- [构建元数据与徽章](metadata-and-badges.md)
- [安全策略](../../SECURITY.md)
