# 构建元数据与徽章

> 写入链路、插件限制、公共 key、体积算法、`-1` / `unknown` 与徽章地址是三个镜像共用的，见 [元数据与徽章（共享）](../common/metadata.md)。本篇只列本镜像的 key 明细、浏览器版本字段，以及本地核对命令。

## 文件与前缀

本镜像写 `.cnb/annotation-chromium.json`（GitHub 侧 `.github/annotation-chromium.json`），除 `revision` 外所有 key 带 `chromium_` 前缀，与 Alpine 的 `image_*`、Firefox 的 `firefox_*` 互不覆盖。

## 生成的 JSON

```json
{
  "chromium_image_ref": "docker.cnb.cool/dtapp/alpine/chromium",
  "chromium_image_version": "3.25.1",
  "chromium_image_digest": "sha256:...",
  "chromium_image_digest_short": "前 12 位",
  "chromium_image_size": "412.7MB",
  "chromium_image_size_arm64": "398.4MB",
  "chromium_base_image": "docker.cnb.cool/dtapp/alpine:3.25.1",
  "chromium_base_digest": "sha256:...",
  "chromium_apk_index_digest": "9f2c…",
  "chromium_apk_versions": "chromium=155.0.8059.84-r0 ca-certificates=20250619-r0 …",
  "chromium_cache": "on",
  "chromium_version": "155.0.8059.84",
  "chromium_built_at": "2026-10-30T07:01:12Z",
  "revision": "提交 SHA"
}
```

| key                           | 语义                                      | 来源                                                                                                          |
|-------------------------------|-------------------------------------------|---------------------------------------------------------------------------------------------------------------|
| `chromium_image_ref`          | 镜像地址（不含标签）                      | 脚本里的 `${IMAGE}`                                                                                           |
| `chromium_image_version`      | 本次产物的 Alpine 版本                    | 从基座容器读出的实际版本（如 `3.25.1`）                                                                       |
| `chromium_image_digest`       | `<alpine 版本>` 多架构 index 摘要         | `imagetools inspect` 的 `Digest:` 行，取不到则退回模板 `{{.Manifest.Digest}}`                                 |
| `chromium_image_digest_short` | 去掉 `sha256:` 后的前 12 位               | 上面的 digest，只用于徽章                                                                                     |
| `chromium_image_size`         | amd64 单平台压缩体积                      | 多架构 index 里 amd64 清单的 config 与各 layer 的 `size` 合计                                                 |
| `chromium_image_size_arm64`   | arm64 单平台压缩体积                      | 同上，换 arm64                                                                                                |
| `chromium_base_image`         | 本次构建叠的基座引用                      | 脚本解析出的 `<仓库 slug>:<alpine 版本>`                                                                      |
| `chromium_base_digest`        | 基座多架构 index 的完整摘要               | `imagetools inspect <基座> --format '{{.Manifest.Digest}}'`                                                   |
| `chromium_apk_index_digest`   | APK 仓库索引的 sha256，装包层击穿点       | build 阶段基座容器里 `apk update` 后对 `/var/cache/apk/APKINDEX.*` 求 `sha256`（按架构）；merge 写 `per-arch` |
| `chromium_apk_versions`       | 关键软件包版本明细（单行 `name=version`） | 产物容器里读 `/lib/apk/db/installed`，按脚本里的关键包清单过滤                                                |
| `chromium_cache`              | 本次是否使用 registry 缓存                | `on` / `off`；索引解析失败时脚本会自动降级成 `off`                                                            |
| `chromium_version`            | 镜像内 Chromium 的精确版本                | `docker run … chromium --version`，取输出第二列                                                               |
| `chromium_built_at`           | UTC 构建时间                              | `date -u +%Y-%m-%dT%H:%M:%SZ`                                                                                 |
| `revision`                    | 构建对应的提交 SHA                        | `CNB_COMMIT` / `GITHUB_SHA`                                                                                   |

## 为什么单独记 Chromium 版本

`<alpine 版本>` 标签固定的是 Alpine 版本，不是浏览器版本。同一个 `latest` / `3.25` / `3.25.1`，今天与一个月后拉到的 chromium 可能不同版本：分支内持续更新 chromium 包（`155.0.8059.84-r0` 这种），重建一次就漂一次。

`EXPECTED_CHROMIUM_MAJOR` 填了只拦主版本跃迁（上游升到 156 就让构建失败），同主版本内的次版本更新照常放行——`chromium_version` 补的正是这个空档：直接回答「这个 digest 里是哪个浏览器」。默认不填则不校验。

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/chromium:3.25.1-linux-amd64 chromium --version
# 输出形如 Chromium 155.0.8059.84   脚本用 awk '{print $2}' 取第二列
```

仓库里的包版本还带 apk 打包修订（`-rN`），那是包名的一部分，不出现在 `chromium --version` 里；镜像内 `/usr/share/alpine-chromium/VERSION` 存的就是这条命令的完整输出。

## 体积与关键包

压缩体积在数百 MB 量级，绝大部分来自 `chromium` 与图形栈（`gtk+3.0`、`pango`、`gdk-pixbuf` 等）及 `font-freefont`。`chromium_apk_versions` 只记关键包：依赖闭包有 180+ 个包，全量记录会淹没徽章与构建公告；它与 `chromium_apk_index_digest` 互补——索引指纹回答「装包层有没有重跑」，包版本回答「重跑后变了什么」。

## 徽章

```text
https://cnb.cool/dtapp/alpine/-/badge/annotation/commit/latest/{key}
```

README 用了 `chromium_image_size`、`chromium_image_size_arm64`、`chromium_version`、`chromium_image_digest_short`。

徽章显示 `unknown` 时：先确认构建成功且 `cnbcool/annotations` 那一步跑过，再查 Commit → 元数据页面里 key 是否存在，最后看日志里有没有「体积解析失败」那一行；只有 `chromium_version` 为 `unknown` 时，先确认 `<alpine 版本>-linux-amd64` 标签在不在。

## 本地核对

```bash
IMAGE=docker.cnb.cool/dtapp/alpine/chromium

# index digest（对应 chromium_image_digest）
docker buildx imagetools inspect "${IMAGE}:latest" --format '{{.Manifest.Digest}}'

# 单平台标签的清单原文（含 layers），以及体积合计
docker buildx imagetools inspect "${IMAGE}:3.25.1-linux-amd64" --raw | head -20
BYTES=$(docker buildx imagetools inspect "${IMAGE}:3.25.1-linux-amd64" --raw \
  | grep -o '"size":[[:space:]]*[0-9]\+' | grep -o '[0-9]\+' | awk '{s+=$1} END{print s+0}')
awk -v b="${BYTES}" 'BEGIN{printf "%.1fMB\n", b/1048576}'

# 这个 digest 里是哪个 Chromium
docker run --rm "${IMAGE}:3.25.1-linux-amd64" chromium --version
```

单平台标签是该架构构建时直接推送的镜像清单（构建时关掉了 attestation），所以 `--raw` 应含 `"layers"`；只有 `manifests` 说明是旧流水线打的标签，按共享页取子清单。

## 相关文档

- [元数据与徽章（共享）](../common/metadata.md)
- [CI 流水线](ci-pipeline.md)
- [镜像与标签](images-and-tags.md)
- [排错手册](troubleshooting.md)
- [维护手册](maintenance.md)
