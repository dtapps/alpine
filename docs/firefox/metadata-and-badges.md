# 构建元数据与徽章

> 写入链路、插件限制、公共 key、体积算法、`-1` / `unknown` 与徽章地址是三个镜像共用的，见 [元数据与徽章（共享）](../common/metadata.md)。本篇只列本镜像的 key 明细、浏览器版本字段，以及本地核对命令。

## 文件与前缀

本镜像写 `.cnb/annotation-firefox.json`（GitHub 侧 `.github/annotation-firefox.json`），除 `revision` 外所有 key 带 `firefox_` 前缀，与 Alpine 的 `image_*`、Chromium 的 `chromium_*` 互不覆盖。

## 生成的 JSON

```json
{
  "firefox_image_ref": "docker.cnb.cool/dtapp/alpine/firefox",
  "firefox_image_version": "3.25.1",
  "firefox_image_digest": "sha256:...",
  "firefox_image_digest_short": "前 12 位",
  "firefox_image_size": "120.5MB",
  "firefox_image_size_arm64": "118.2MB",
  "firefox_base_image": "docker.cnb.cool/dtapp/alpine:3.25.1",
  "firefox_base_digest": "sha256:...",
  "firefox_apk_index_digest": "9f2c…",
  "firefox_apk_versions": "firefox=161.0.1-r0 ca-certificates=20250619-r0 …",
  "firefox_cache": "on",
  "firefox_version": "161.0.1",
  "firefox_built_at": "2026-12-06T18:05:12Z",
  "revision": "提交 SHA"
}
```

| key                          | 语义                                      | 来源                                                                                                          |
|------------------------------|-------------------------------------------|---------------------------------------------------------------------------------------------------------------|
| `firefox_image_ref`          | 镜像地址（不含标签）                      | 脚本里的 `${IMAGE}`                                                                                           |
| `firefox_image_version`      | 本次产物的 Alpine 版本                    | 从基座容器读出的实际版本（如 `3.25.1`）                                                                       |
| `firefox_image_digest`       | `<alpine 版本>` 多架构 index 摘要         | `imagetools inspect` 的 `Digest:` 行，取不到则退回模板 `{{.Manifest.Digest}}`                                 |
| `firefox_image_digest_short` | 去掉 `sha256:` 后的前 12 位               | 上面的 digest，只用于徽章                                                                                     |
| `firefox_image_size`         | amd64 单平台压缩体积                      | 多架构 index 里 amd64 清单的 config 与各 layer 的 `size` 合计                                                 |
| `firefox_image_size_arm64`   | arm64 单平台压缩体积                      | 同上，换 arm64                                                                                                |
| `firefox_base_image`         | 本次构建叠的基座引用                      | 脚本解析出的 `<仓库 slug>:<alpine 版本>`                                                                      |
| `firefox_base_digest`        | 基座多架构 index 的完整摘要               | `imagetools inspect <基座> --format '{{.Manifest.Digest}}'`                                                   |
| `firefox_apk_index_digest`   | APK 仓库索引的 sha256，装包层击穿点       | build 阶段基座容器里 `apk update` 后对 `/var/cache/apk/APKINDEX.*` 求 `sha256`（按架构）；merge 写 `per-arch` |
| `firefox_apk_versions`       | 关键软件包版本明细（单行 `name=version`） | 产物容器里读 `/lib/apk/db/installed`，按脚本里的关键包清单过滤                                                |
| `firefox_cache`              | 本次是否使用 registry 缓存                | `on` / `off`；索引解析失败时脚本会自动降级成 `off`                                                            |
| `firefox_version`            | 镜像内 Firefox 的精确版本                 | `docker run … firefox --version`，取输出第三列（`Mozilla Firefox 161.0.1`）                                   |
| `firefox_built_at`           | UTC 构建时间                              | `date -u +%Y-%m-%dT%H:%M:%SZ`                                                                                 |
| `revision`                   | 构建对应的提交 SHA                        | `CNB_COMMIT` / `GITHUB_SHA`                                                                                   |

## 为什么单独记 Firefox 版本

`<alpine 版本>` 标签固定的是 Alpine 版本，不是浏览器版本。同一个 `latest` / `3.25` / `3.25.1`，今天与一个月后拉到的 firefox 可能不同版本：分支内持续更新 firefox 包（`161.0.1-r0` 这种），重建一次就漂一次。标签本身给不出答案——`org.opencontainers.image.version` 是 Alpine 版本。

`EXPECTED_FIREFOX_MAJOR` 填了只拦主版本跃迁（上游升到 162 就让构建失败），同主版本内的次版本更新照常放行——`firefox_version` 补的正是这个空档：直接回答「这个 digest 里是哪个浏览器」。默认不填则不校验。

```bash
docker run --rm docker.cnb.cool/dtapp/alpine/firefox:3.25.1-linux-amd64 firefox --version
# 输出形如 Mozilla Firefox 161.0.1   脚本用 awk '{print $3}' 取第三列
```

仓库里的包版本还带 apk 打包修订（`-rN`），那是包名的一部分，不出现在 `firefox --version` 里；镜像内 `/usr/share/alpine-firefox/VERSION` 存的就是这条命令的完整输出。

## 体积与关键包

压缩体积在一百多 MB 量级，绝大部分来自 `firefox` 与图形栈（`gtk+3.0`、`pango`、`gdk-pixbuf` 等）及 `font-freefont`。`firefox_apk_versions` 只记关键包：Firefox 在 Alpine 3.25 上有 51 个直接依赖，连同传递依赖更多，全量记录会淹没徽章与构建公告；它与 `firefox_apk_index_digest` 互补——索引指纹回答「装包层有没有重跑」，包版本回答「重跑后变了什么」。

## 徽章

```text
https://cnb.cool/dtapp/alpine/-/badge/annotation/commit/latest/{key}
```

README 用了 `firefox_image_size`、`firefox_image_size_arm64`、`firefox_version`、`firefox_image_digest_short`。

徽章显示 `unknown` 时：先确认构建成功且 `cnbcool/annotations` 那一步跑过，再查 Commit → 元数据页面里 key 是否存在，最后看日志里有没有「体积解析失败」那一行；只有 `firefox_version` 为 `unknown` 时，先看冒烟阶段的 `firefox --version` 输出。

## 本地核对

```bash
IMAGE=docker.cnb.cool/dtapp/alpine/firefox

# index digest（对应 firefox_image_digest）
docker buildx imagetools inspect "${IMAGE}:latest" --format '{{.Manifest.Digest}}'

# 单平台标签的清单原文（含 layers），以及体积合计
docker buildx imagetools inspect "${IMAGE}:3.25.1-linux-amd64" --raw | head -20
BYTES=$(docker buildx imagetools inspect "${IMAGE}:3.25.1-linux-amd64" --raw \
  | grep -o '"size":[[:space:]]*[0-9]\+' | grep -o '[0-9]\+' | awk '{s+=$1} END{print s+0}')
awk -v b="${BYTES}" 'BEGIN{printf "%.1fMB\n", b/1048576}'

# 这个 digest 里是哪个 Firefox
docker run --rm "${IMAGE}:3.25.1-linux-amd64" firefox --version
```

单平台标签是该架构构建时直接推送的镜像清单（构建时关掉了 attestation），所以 `--raw` 应含 `"layers"`；只有 `manifests` 说明是旧流水线打的标签，按共享页取子清单。

## 相关文档

- [元数据与徽章（共享）](../common/metadata.md)
- [CI 流水线](ci-pipeline.md)
- [镜像与标签](images-and-tags.md)
- [排错手册](troubleshooting.md)
- [维护手册](maintenance.md)
